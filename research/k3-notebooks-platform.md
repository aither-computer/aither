# Kubeflow Notebooks / Workspaces and the Kubeflow platform layer

Research date: 2026-11-24. All facts come from the sources below unless Section 8 says otherwise.

Source prefixes used in the tables:

| Prefix | Repository and revision |
|---|---|
| `NB2:` | `kubeflow/notebooks`, branch `notebooks-v2` (default branch), commit `8425181` of 2026-11-24 |
| `NB1:` | `kubeflow/notebooks`, branch `notebooks-v1`, commit `72bbd50` of 2026-11-03 |
| `DASH:` | `kubeflow/dashboard`, branch `main`, commit `08a23e1` of 2026-11-18 |
| `KCD:` | `kubeflow/community-distribution` (the new name of `kubeflow/manifests`), branch `master`, commit `d755abc` of 2026-11-24 |
| `COMM:` | `kubeflow/community`, branch `master`, commit `f58cfcc` of 2026-11-06 |
| `DOCS:` | `kubeflow/website`, `content/en/docs/`, commit `9b39add` of 2026-11-23 |

Status words: GA, beta, preview, deprecated, unknown. Two more words are necessary here: `planned` (on a roadmap, no code) and `absent` (users ask for it, the product does not have it).

## 1. Summary

- Kubeflow is a set of Kubernetes controllers and web apps for ML. This file covers the interactive environments (Notebooks v1, Workspaces v2) and the platform layer (dashboard, profiles, authentication, installation, releases).
- Workspaces v2.0.0 ("Initial Release of Kubeflow Workspaces") came out on 2026-11-06. The Kubeflow Community Distribution 26.10.0 (2026-11-06) enables it by default.
- Notebooks v1 (latest v1.11.1, 2026-11-03) is off by default in 26.10. The distribution will remove it in 27.03.
- v1 gives the user a raw `PodSpec`. v2 gives the user three choices (kind, image option, pod option) that an administrator defines in a cluster-scoped `WorkspaceKind`.
- The platform layer is not one product. It is Istio + oauth2-proxy + Dex + cert-manager + a Profile controller + an access API + a dashboard that shows each app in an iframe.
- Identity moves between services as two HTTP headers (`kubeflow-userid`, `kubeflow-groups`). Each backend asks Kubernetes RBAC (`SubjectAccessReview`) for each request.
- Installation is `kustomize build example | kubectl apply` in a retry loop. Helm charts are experimental. An upgrade is a re-apply plus manual steps for each version.
- The full default install requests about 4.4 CPU cores, 12.3 Gi of memory and 65 GB of volumes before user workloads.
- Releases use calendar versions (`YY.MM`), two each year, with about six months of best-effort support.
- Users are ML engineers and platform teams. In the 2023 survey, 49% ran Kubeflow in production and 52% installed from the raw manifests.

## 2. Architecture

### 2.1 Services, controllers and the state that each owns

| Component | Type | State that it owns | Talks to |
|---|---|---|---|
| Workspace controller (`NB2:workspaces/controller`) | Go, Kubebuilder, one manager with two reconcilers and two validation webhooks | `Workspace` and `WorkspaceKind` custom resources (status), and for each Workspace one `ServiceAccount`, one `StatefulSet`, one `Service`, one Istio `VirtualService`, N `RoleBinding`s | Kubernetes API; `pods/exec` for activity probes; ConfigMaps with label `workspaces.kubeflow.org/image-source=true` for icons |
| Workspaces backend (`NB2:workspaces/backend`) | Go REST "backend for frontend", path prefix `/api/v1` | None. It reads and writes Kubernetes objects. | Kubernetes API (with its own ServiceAccount), `SubjectAccessReview` API, metrics-server |
| Workspaces frontend (`NB2:workspaces/frontend`) | React 18 + PatternFly 6 + `mod-arch` packages, static files | None | Backend REST API |
| Notebook controller (`NB1:components/notebook-controller`) | Go, Kubebuilder, two reconcilers (Notebook, Culling) | `Notebook` custom resource; one `StatefulSet`, one `Service`, one `VirtualService` for each Notebook | Kubernetes API; HTTP GET to each notebook server `/api/kernels` |
| Jupyter, Volumes, TensorBoards web apps (`NB1:components/crud-web-apps`) | Python Flask backends + Angular frontends | None | Kubernetes API, `SubjectAccessReview` |
| Tensorboard controller, PVCViewer controller (`NB1:components/`) | Go, Kubebuilder | `Tensorboard` and `PVCViewer` custom resources; a Deployment + Service + VirtualService for each | Kubernetes API |
| Central dashboard (`DASH:components/centraldashboard`) | Node.js Express server + Polymer web components | None. It reads the ConfigMap `dashboard-config`. | KFAM (`http://profiles-kfam.kubeflow:8081/kfam`), Kubernetes API, Prometheus (optional) |
| Profile controller (`DASH:components/profile-controller`) | Go, Kubebuilder | `Profile` custom resource; the namespace and its RBAC, quota and Istio policy | Kubernetes API; cloud IAM APIs through plugins |
| KFAM, access management (`DASH:components/access-management`) | Go REST service. Its manifests are a Kustomize component (`components/kfam`) of the profile controller manifests. Service `profiles-kfam`, port 8081. | None. Contributors exist as `RoleBinding` + `AuthorizationPolicy` objects. | Kubernetes API |
| PodDefaults webhook (`DASH:components/poddefaults-webhooks`) | Go mutating admission webhook | `PodDefault` custom resource (no controller) | Kubernetes API server calls it for each Pod create |
| Istio (istiod, ingress gateway, CNI, optional ambient mode) (`KCD:common/istio`) | Service mesh | Routes (`VirtualService`), authn (`RequestAuthentication`), authz (`AuthorizationPolicy`) | All traffic |
| oauth2-proxy (`KCD:common/oauth2-proxy`) | External authorizer for the gateway | Session cookie `oauth2_proxy_kubeflow` | Dex (or another OIDC provider) |
| Dex (`KCD:common/dex`) | OIDC identity broker, namespace `auth` | Clients, passwords, auth codes in Kubernetes custom resources (`storage.type: kubernetes`) | Upstream identity providers |
| cert-manager (`KCD:common/cert-manager`) | Certificate controller | Certificates for admission webhooks | Kubernetes API |
| Knative Serving / Eventing (`KCD:common/knative`) | Used by KServe only | | |

### 2.2 How the parts talk

1. A browser request goes to the Istio ingress gateway (`Gateway` `kubeflow/kubeflow-gateway`).
2. If the request has no `Authorization` header, an `AuthorizationPolicy` with `action: CUSTOM` sends it to oauth2-proxy. oauth2-proxy checks the cookie or starts the OIDC login with Dex. On success it adds `Authorization: Bearer <ID token>`.
3. A `RequestAuthentication` on the gateway verifies the JWT. It copies the claim `email` to the header `kubeflow-userid` and the claim `groups` to `kubeflow-groups`.
4. A `DENY` policy rejects each request that has no verified JWT. The paths `/dex/*` and `/oauth2/*` are exempt.
5. `VirtualService` objects route by URL path: `/` to the dashboard, `/jupyter/`, `/volumes/`, `/tensorboards/`, `/workspaces/` (frontend), `/workspaces/api/` (backend), `/pipeline/`, `/kserve-endpoints/`, `/notebook/<ns>/<name>/`, `/workspace/connect/<ns>/<name>/<port>/`. The v1 web app routes add the header `x-forwarded-prefix`.
6. The dashboard shows each app in an iframe and tells it the selected namespace with `postMessage`.
7. Each backend reads `kubeflow-userid` and sends a `SubjectAccessReview` for the verb and resource of the request.
8. Traffic into a profile namespace passes the Istio `AuthorizationPolicy` of that namespace. The policy compares `kubeflow-userid` with the owner or a contributor.

### 2.3 External systems that the layer needs

- A Kubernetes cluster. 26.03 validated Kubernetes 1.34+. The 26.10.0 release notes name CI tests on Kubernetes 1.35 to 1.37.0 with KinD 0.33.0.
- A default `StorageClass` with dynamic provisioning (each notebook home is a PVC). Workspaces also needs the label `workspaces.kubeflow.org/can-use=true` on a StorageClass.
- Kustomize and kubectl (26.03 lists Kustomize 5.8.1).
- An identity provider is optional. Dex has one static user by default (`user@example.com` / `12341234`).
- HTTPS termination in front of the gateway for each access that is not `localhost`, because the web apps use secure cookies.
- GPU device plugins if users select GPUs (`nvidia.com/gpu`, `amd.com/gpu`, `habana.ai/gaudi` are the default keys).
- metrics-server for the Workspace resource cards. Prometheus is optional (dashboard charts, controller `ServiceMonitor`).
- Linux kernel settings for the test cluster: `fs.inotify.max_user_instances=2280`, `fs.inotify.max_user_watches=1255360`.

## 3. Capability inventory

### 3.1 Notebooks v1

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K3-01 | `Notebook` custom resource | Declares one notebook server | Group `kubeflow.org`, versions `v1` (storage), `v1beta1`, `v1alpha1`. `spec.template.spec` is a full `corev1.PodSpec`. `status` has `conditions[]`, `readyReplicas`, `containerState`. | deprecated (off by default in KCD 26.10, removal in 27.03) | `NB1:components/notebook-controller/api/v1/notebook_types.go` |
| K3-02 | Notebook controller | Gets a running server from the resource | Creates a `StatefulSet` with the Notebook name (replicas 1, selector label `statefulset=<name>`), a `Service` (port 80 to container port 8888) and, if `USE_ISTIO=true`, a `VirtualService` on `ISTIO_GATEWAY` (default `kubeflow/kubeflow-gateway`) with prefix `/notebook/<ns>/<name>/`. The pod name is always `<name>-0`. | deprecated | `NB1:components/notebook-controller/controllers/notebook_controller.go` |
| K3-03 | Defaults that the controller injects | Writes a minimal spec | Sets `workingDir=/home/jovyan` if empty, container port 8888, env `NB_PREFIX=/notebook/<ns>/<name>`, `fsGroup: 100` unless `ADD_FSGROUP=false`. Copies all Notebook annotations to the pod. | deprecated | same file, `generateStatefulSet`, `setPrefixEnvVar` |
| K3-04 | Stop and start | Frees compute, keeps the volumes | Annotation `kubeflow-resource-stopped` on the Notebook makes the controller set replicas to 0. Removal sets replicas to 1. | deprecated | same file; `culling_controller.go` (`STOP_ANNOTATION`) |
| K3-05 | Idle culling | Administrator stops idle servers automatically | Second reconciler. Off by default (`ENABLE_CULLING=false`). Each `IDLENESS_CHECK_PERIOD` (1 min) it calls `GET http://<name>.<ns>.svc.<domain>/notebook/<ns>/<name>/api/kernels`. It keeps annotations `notebooks.kubeflow.org/last-activity` and `notebooks.kubeflow.org/last_activity_check_timestamp`. After `CULL_IDLE_TIME` (1440 min) with no activity it sets the stop annotation. It reads Jupyter kernels only. | deprecated | `NB1:components/notebook-controller/controllers/culling_controller.go` |
| K3-06 | Routes for IDEs that are not Jupyter | Runs code-server or RStudio behind the same URL scheme | Annotation `notebooks.kubeflow.org/http-rewrite-uri` replaces the rewrite target. Annotation `notebooks.kubeflow.org/http-headers-request-set` (JSON map) sets request headers, for example `X-RStudio-Root-Path`. | deprecated | `notebook_controller.go` (`generateVirtualService`) |
| K3-07 | Notebook status and events | Sees why a server does not start | Status copies pod conditions and the container state. The controller watches events of the StatefulSet and the pod (`predNBEvents`, `isStsOrPodEvent`). | deprecated | `notebook_controller.go` |
| K3-08 | Controller metrics | Administrator monitors use | Prometheus metrics `notebook_running`, `notebook_create_total`, `notebook_create_failed_total`, `notebook_culling_total`, `last_notebook_culling_timestamp_seconds`. | deprecated | `NB1:components/notebook-controller/pkg/metrics/metrics.go` |
| K3-09 | Jupyter web app (JWA) | Lists, creates, deletes, starts, stops and opens notebook servers in a namespace | Flask REST API: `GET/POST /api/namespaces/<ns>/notebooks`, `/notebooks/<name>`, `/api/config`, `/api/gpus`, `/api/namespaces/<ns>/poddefaults`, `/pvcs`. It fills a Notebook YAML template and creates the resource. It adds annotations `notebooks.kubeflow.org/creator` and `notebooks.kubeflow.org/server-type`. | deprecated | `NB1:components/crud-web-apps/jupyter/backend` |
| K3-10 | Spawner form policy | Administrator sets defaults and locks fields | File `spawner_ui_config.yaml` in a ConfigMap. Each field has `value` and optional `readOnly: true`. Flags `allowCustomImage`, `hideRegistry`, `hideTag`, `imagePullPolicy`. | deprecated | `NB1:components/crud-web-apps/jupyter/manifests/base/configs/spawner_ui_config.yaml` |
| K3-11 | Three image groups | User selects JupyterLab, code-server or RStudio | `image` (Jupyter-like, path from `NB_PREFIX`), `imageGroupOne` (VS Code-like, rewrite to `/`), `imageGroupTwo` (RStudio-like, rewrite to `/` plus header `X-RStudio-Root-Path`). Each group has a default and a list. | deprecated | same file |
| K3-12 | CPU and memory | User sets requests | Defaults `cpu: "0.5"`, `memory: "1.0Gi"`. `limitFactor: "1.2"` multiplies the request to get the limit. `"none"` disables the limit. | deprecated | same file |
| K3-13 | GPU selection | User selects a vendor and a count | `gpus.value.vendors[]` has `limitsKey` and `uiName`. Defaults: `nvidia.com/gpu`, `amd.com/gpu`, `habana.ai/gaudi`. `num` is one of `none`, 1, 2, 4, 8. The form writes `resources.limits[<limitsKey>]`. | deprecated | same file; `DOCS:components/notebooks/quickstart-guide.md` |
| K3-14 | Workspace volume and data volumes | User gets a persistent home and mounts more volumes | Default: new PVC `{notebook-name}-workspace`, 5Gi, `ReadWriteOnce`, mount `/home/jovyan`. Data volumes are new PVCs or `existingSource.persistentVolumeClaim`. | deprecated | same file |
| K3-15 | Affinity and toleration presets | User selects a node pool by name | `affinityConfig.options[]` (`configKey`, `displayName`, `affinity`) and `tolerationGroup.options[]` (`groupKey`, `displayName`, `tolerations`). | deprecated | same file |
| K3-16 | Shared memory switch | PyTorch data loaders work | Adds volume `dshm` (`emptyDir`, `medium: Memory`) at `/dev/shm`. Default on. | deprecated | `NB1:components/crud-web-apps/jupyter/backend/apps/common/form.py` |
| K3-17 | PodDefault selection ("configurations") | User adds credentials or env to the pod | The form lists the `PodDefault` objects of the namespace and puts their selector labels on the pod. The webhook (K3-85) does the injection. | deprecated | `DOCS:components/notebooks/quickstart-guide.md` |
| K3-18 | Notebook details | User reads events, pod state and logs | Routes `/notebooks/<name>/events`, `/pod`, `/pod/<pod>/logs`. | deprecated | `NB1:components/crud-web-apps/jupyter/backend` |
| K3-19 | Volumes web app (VWA) | User lists, creates and deletes PVCs and sees which pods use them | Routes `GET/POST /api/namespaces/<ns>/pvcs`, `/pvcs/<name>`, `/pvcs/<name>/events`, `/pvcs/<name>/pods`, `DELETE /pvcs/<pvc>`, `POST /viewers`, `DELETE /viewers/<viewer>`. | deprecated | `NB1:components/crud-web-apps/volumes/backend` |
| K3-20 | PVC file browser | User opens the files of a volume in the browser | `PVCViewer` resource: `spec.pvc`, `spec.podSpec`, `spec.networking` (`targetPort`, `basePrefix`, `rewrite`, `timeout`), `spec.rwoScheduling`. Status has `ready`, `url` and Deployment conditions. A controller runs the viewer pod and exposes it at the URL (the reconcile code was not read). | deprecated | `NB1:components/pvcviewer-controller/api/v1alpha1/pvcviewer_types.go` |
| K3-21 | TensorBoards web app (TWA) | User starts a TensorBoard on a log path | Routes `GET/POST /api/namespaces/<ns>/tensorboards` and helper lists for PVCs and PodDefaults. | deprecated | `NB1:components/crud-web-apps/tensorboards/backend` |
| K3-22 | `Tensorboard` resource and controller | Declares a TensorBoard | `spec.logspath` accepts `pvc://<pvc-name>/<path>`, `gs://`, `s3://`, `/cns/`. The controller makes a Deployment, a Service and a VirtualService at `/tensorboard/<ns>/<name>/`. `TENSORBOARD_IMAGE` sets the image. `RWO_PVC_SCHEDULING=true` puts the pod on the node that has the RWO volume. | deprecated | `NB1:components/tensorboard-controller` |
| K3-23 | Web app authentication and authorization | Each user sees only permitted namespaces | User name from header `USERID_HEADER` (default `kubeflow-userid`) minus `USERID_PREFIX`. Each call makes a `SubjectAccessReview`. `APP_DISABLE_AUTH=true` skips the check. `APP_SECURE_COOKIES=true` is the default. | deprecated | `NB1:components/crud-web-apps/common/backend/kubeflow/kubeflow/crud_backend/authz.py`, `settings.py` |
| K3-24 | Example images (15) | User starts from a prepared image | Tree: `base` then `jupyter`, `codeserver`, `rstudio`; then `jupyter-scipy`, `jupyter-pytorch`, `jupyter-pytorch-full`, `jupyter-pytorch-cuda`, `jupyter-pytorch-cuda-full`, `jupyter-tensorflow`, `jupyter-tensorflow-full`, `jupyter-tensorflow-cuda`, `jupyter-tensorflow-cuda-full`, `codeserver-python`, `rstudio-tidyverse`. Registry `ghcr.io/kubeflow/kubeflow/notebook-servers/<name>`. | GA (Workspaces sample kinds use the same images) | `DOCS:components/notebooks/container-images.md`; `NB1:components/example-notebook-servers` |
| K3-25 | Contract for a custom image | Administrator builds an image that works | HTTP on port 8888 below the path in `NB_PREFIX`; header `Access-Control-Allow-Origin: *` (iframes); user `jovyan`, UID 1000, home `/home/jovyan`; must start with an empty PVC at home. Images use s6-overlay: scripts in `/etc/cont-init.d/`, services in `/etc/services.d/`. | GA | `DOCS:components/notebooks/container-images.md` |
| K3-26 | kubectl from the notebook | User creates Kubernetes resources from a cell | The pod runs as ServiceAccount `default-editor`, bound to ClusterRole `kubeflow-edit` in the namespace. | deprecated (v2 uses K3-37) | `DOCS:components/notebooks/submit-kubernetes.md` |

### 3.2 Workspaces (Notebooks v2)

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K3-27 | `Workspace` custom resource | Declares one environment by three choices | `kubeflow.org/v1beta1`, namespaced, short name `ws`. `spec`: `paused`, `displayName`, `kind` (immutable), `podTemplate.volumes` (`home`, `data[]`, `secrets[]`), `podTemplate.options` (`imageConfig`, `podConfig` ids). It is not a PodSpec wrapper. | GA (v2.0.0; API version `v1beta1`) | `NB2:workspaces/controller/api/v1beta1/workspace_types.go` |
| K3-28 | `WorkspaceKind` custom resource | Administrator defines one type of environment | Cluster-scoped, short name `wsk`. `spec.spawner`, `spec.podTemplate`, `spec.activityRules[]`, `spec.filterRules[]`. Only the `podTemplate` type exists. | GA | `NB2:workspaces/controller/api/v1beta1/workspacekind_types.go` |
| K3-29 | Image options | User selects software from an approved list | `spec.podTemplate.options.imageConfig.values[]`: `id`, `spawner` (`displayName`, `description`, `labels[]`, `hidden`), `redirect`, `spec` (`image`, `imagePullPolicy`, `ports[]` with `id`, `port`, `displayName`). `spawner.default` names the default id. | GA | same file |
| K3-30 | Pod options | User selects compute from an approved list | `podConfig.values[].spec`: `affinity`, `nodeSelector`, `tolerations`, `resources`, `schedulerName`, `podMetadata`, `statefulSetMetadata`, `extraEnv`. One option holds all settings that a GPU node needs. | GA | same file |
| K3-31 | Option redirects | Administrator moves users from an old option to a new one | `redirect.to` names another option id; `redirect.message` has `level` (`Info`, `Warning`, `Danger`) and `text`. The controller follows the chain and writes `status.podTemplateOptions.<opt>.desired`, `.redirectChain[]` and `status.pendingRestart=true`. The running pod keeps the old option. | GA | `NB2:workspaces/controller/internal/controller/workspace_controller.go` (`getImageConfig`, `getPodConfig`) |
| K3-32 | Options are immutable while in use | Administrator cannot break a Workspace by an edit | Update webhook rejects a change or a removal of an option `spec` if a Workspace uses it. It rejects redirect cycles and an unknown default. | GA | `NB2:workspaces/controller/internal/webhook/workspacekind_webhook.go` |
| K3-33 | WorkspaceKind delete protection | Administrator cannot delete a kind that Workspaces use | The controller adds a finalizer to the kind on first use. The delete webhook returns HTTP 409 if `status.workspaces > 0` or the finalizer is present. | GA | same file (`ValidateDelete`) |
| K3-34 | Workspace controller | Gets a running environment from the resource | For each Workspace it reconciles, in this order: ServiceAccount, StatefulSet, Service (`ClusterIP`), VirtualService (if `USE_ISTIO`), RoleBindings, pod restart check, status, activity. Names use `generateName: ws-<name>-`; the controller finds its objects by an owner index, not by name. | GA | `workspace_controller.go` (`Reconcile`) |
| K3-35 | Pause and resume | User frees compute, keeps the volumes | `spec.paused=true` sets StatefulSet replicas to 0. `status.pauseTime` holds the time. The backend action is `POST .../actions/pause` with `{"paused": bool}`. | GA | `workspace_controller.go`; `NB2:workspaces/backend/api/workspace_actions_handler.go` |
| K3-36 | Workspace state | User sees one clear state and a message | `status.state` is one of `Running`, `Terminating`, `Paused`, `Pending`, `Error`, `Unknown`. `status.stateMessage` is for humans only. The controller derives them from the StatefulSet generation, the pod phase, the `PodScheduled` and `Ready` conditions, container wait reasons (`CrashLoopBackOff`, `ImagePullBackOff`) and the last warning event. | GA | `workspace_controller.go` (`generateWorkspaceState`) |
| K3-37 | ServiceAccount for each Workspace | Administrator gives a kind access to cluster APIs or cloud identity | The controller creates and owns `ws-<name>-<suffix>`. `WorkspaceKind.spec.podTemplate.serviceAccount.clusterRoles[]` become namespaced `RoleBinding`s. `serviceAccount.metadata` adds labels and annotations (EKS IRSA, GKE, Azure workload identity). | GA | `workspacekind_types.go`; `workspace_controller.go` (`reconcileRoleBindings`) |
| K3-38 | HTTP route for each port | User clicks "Connect" for each service of the image | Path `/workspace/connect/<namespace>/<workspace>/<portId>/`. Kind-level `ports[]` define `id`, `protocol` (only `HTTP`), `defaultDisplayName`, `httpProxy.removePathPrefix`, `httpProxy.requestHeaders` (`set`, `add`, `remove`). The controller writes one Istio `HTTPRoute` for each port. | GA | `workspace_controller.go` (`generateVirtualService`) |
| K3-39 | Env var templates | Administrator passes the URL prefix to the IDE | `extraEnv` values are Go templates with one function: `httpPathPrefix(portId)`. Example: `NB_PREFIX={{ httpPathPrefix "jupyterlab" }}`. Kind-level vars come first; a pod option var with the same name replaces the value and keeps the position. | GA | `workspace_controller.go` (`generateContainerEnv`) |
| K3-40 | Volumes and secrets | User mounts a home volume, data volumes and secrets | `volumes.home` (PVC name; mount path from the kind, immutable), `volumes.data[]` (`pvcName`, `mountPath`, `readOnly`), `volumes.secrets[]` (`secretName`, `mountPath`, `defaultMode` default 420). The kind adds `extraVolumes` and `extraVolumeMounts`. A second mount on a used path is silently dropped. | GA | `workspace_types.go`; `generateStatefulSet` |
| K3-41 | Activity probe | Administrator defines "active" for each kind | `activityProbe.podExec.script` (max 2048 chars, with shebang) runs in the main container through the exec API. It writes JSON to `$OUTPUT_JSON_PATH`: `has_activity` (bool) or `last_activity` (ISO 8601). Defaults: `probeIntervalSeconds` 3600, `minProbeIntervalSeconds` 300, `timeoutSeconds` 60. | GA | `workspacekind_types.go`; `NB2:workspaces/controller/internal/helper/probe.go` |
| K3-42 | Activity rules (automatic pause) | Administrator pauses idle Workspaces with different limits for each team or hardware | `activityRules[]`: `config.secondsSinceActive` (min 16), `config.minRunningSeconds`, `match[]` on namespace labels or pod option labels, `effect.pauseWorkspace` (true, false or absent). First match wins. | GA | `workspacekind_types.go`; `workspace_activity.go` |
| K3-43 | Filter rules | Administrator hides or denies kinds and options by namespace or by the other selected option | `filterRules[]`: `scope` (`WORKSPACE_KIND`, `POD_CONFIG`, `IMAGE_CONFIG`), `effect.ui.hide`, `effect.api.hide`, `effect.api.deny` + `denyMessage`, `match[]` on namespace, image option or pod option labels. Only the backend evaluates them. | GA (UI editor for rules is a v2.1.0 item) | `workspacekind_types.go`; `NB2:workspaces/backend/internal/filterrules/engine.go` |
| K3-44 | Spawner metadata | Administrator names, describes, hides or deprecates a kind | `spawner`: `displayName`, `description`, `hidden`, `deprecated`, `deprecationMessage`, `icon`, `logo`. An asset is a URL or a ConfigMap key (SVG only). Status keeps the `sha256` of each asset. | GA | `workspacekind_types.go` |
| K3-45 | Usage counts | Administrator sees how many Workspaces use a kind or an option | `status.workspaces` and `status.podTemplateOptions.{imageConfig,podConfig}[].workspaces`. | GA | `workspacekind_types.go`; `workspacekind_controller.go` |
| K3-46 | Admission validation | A bad resource fails at `kubectl apply` | CEL rules in the CRD (immutable `kind`, immutable home mount path, exactly-one-of checks) plus two validation webhooks with cert-manager certificates. | GA | `NB2:workspaces/controller/internal/webhook/` |
| K3-47 | Backend API: Workspaces | The UI (or a script) manages Workspaces | `GET /workspaces`, `GET/POST /workspaces/{ns}`, `GET/PUT/DELETE /workspaces/{ns}/{name}`, `POST .../actions/pause`, `GET .../podtemplate/details`, `.../podtemplate/logs/batch`, `.../podtemplate/resources`. JSON envelopes `{data: ...}`. The README says the API is not a stable public API. | GA (not a stable public API) | `NB2:workspaces/backend/openapi/swagger.json`; `backend/README.md` |
| K3-48 | Backend API: kinds and option values | The UI shows the options that the context permits | `GET/POST /workspacekinds`, `GET/PUT/DELETE /workspacekinds/{name}`, `GET .../assets/icon`, `.../assets/logo`, `POST .../podtemplate/options/listvalues` with a context (namespace, selected image option, selected pod option). | GA | same |
| K3-49 | Backend API: namespaces, storage, secrets | The UI creates volumes and secrets in the wizard | `GET /namespaces`, `GET /storageclasses` (only label `workspaces.kubeflow.org/can-use=true`; annotations `display-name`, `description`), `GET/POST /persistentvolumeclaims/{ns}`, `DELETE .../{name}`, `GET/POST /secrets/{ns}`, `GET/PUT/DELETE /secrets/{ns}/{name}`. Labels `workspaces.kubeflow.org/can-mount` and `can-update` gate objects. | GA | same; `NB2:workspaces/backend/internal/models/common/funcs.go` |
| K3-50 | Backend authentication and authorization | Each request runs with the rights of the user | User and groups from request headers (a prefix can be removed). For each request the backend builds a resource policy (verb + resource + namespace + name) and calls `SubjectAccessReview`. Allow and deny results are cached for 10 s. | GA | `NB2:workspaces/backend/internal/auth/` |
| K3-51 | Optimistic lock on update | Two editors do not overwrite each other | `PUT` needs the opaque `revision` from the last `GET`. A stale value gives HTTP 409. | GA | `NB2:workspaces/backend/internal/models/workspaces/types_write.go` |
| K3-52 | Audit annotations | User sees who created and changed a Workspace | Annotations `workspaces.kubeflow.org/created-by`, `updated-by`, `updated-at`. | GA | `NB2:workspaces/backend/internal/models/common/funcs.go` |
| K3-53 | Pod logs API | User reads container logs in the UI | Query parameters `container`, `tailLines` (default 1000), `sinceTime` (RFC 3339), `previous`. Batch response, no stream. | GA | `NB2:workspaces/backend/api/workspace_podtemplate_logs_handler.go` |
| K3-54 | Resource use API | User sees CPU and memory of the Workspace | Reads metrics-server for the pod containers. | GA | `NB2:workspaces/backend/api/workspace_podtemplate_resources_handler.go` |
| K3-55 | Frontend: Workspace list and actions | User lists, starts, stops, connects, edits and deletes | Routes `workspaces`, `workspaceCreate`, `workspaceEdit`. Start and stop modals show redirect information. Connect opens the HTTP path of a port. | GA | `NB2:workspaces/frontend/src/app/pages/Workspaces` |
| K3-56 | Frontend: create and edit wizard | User selects kind, image, pod option, volumes and secrets | Steps: kind, image, pod config, properties (volumes, secrets, with create and attach modals), summary with a diff section and redirect icons. Label filters on option lists. | GA | `.../pages/Workspaces/Form` |
| K3-57 | Frontend: Workspace details | User inspects one Workspace | Tabs: overview, activity, logs (with toolbar), pod template, resource cards. | GA | `.../pages/Workspaces/Details` |
| K3-58 | Frontend: WorkspaceKind administration | Administrator manages kinds in the UI | List, summary, details (overview, images, pod configs, namespaces), form (properties, images and ports, pod configs and tolerations, pod template and activity probe, activity rules), YAML editor with a JSON schema, file upload. | GA | `.../pages/WorkspaceKinds` |
| K3-59 | Sample kinds | Administrator starts from a commented example | `jupyterlab`, `codeserver`, `rstudio` WorkspaceKind YAML files. The JupyterLab probe script calls `http://127.0.0.1:8888{NB_PREFIX}/api/status`. | GA | `NB2:workspaces/controller/manifests/kustomize/samples/` |
| K3-60 | Controller operations settings | Administrator tunes the controller | Flags and env: `--leader-elect`, `MAX_CONCURRENT_RECONCILES` (10), `CLIENT_QPS` (50), `CLIENT_BURST` (100), `USE_ISTIO`, `ISTIO_GATEWAY`, `ISTIO_HOSTS` (`*`), `CLUSTER_DOMAIN`, `WATCH_WARNING_EVENTS` (true), `ENABLE_WEBHOOKS`. Kustomize components: `istio`, `certmanager`, `prometheus` (ServiceMonitor). Namespace `kubeflow-workspaces` has a default-deny NetworkPolicy. | GA | `NB2:workspaces/controller/cmd/main.go`, `manifests/kustomize/` |
| K3-61 | Standalone deployment | Run Workspaces without the Kubeflow platform | Epic #1336, milestone v2.1.0, due 2027-02-15. Today Workspaces needs the Community Distribution. | planned | `NB2:README.md`; `DOCS:components/workspaces/operator-guides/deployment-guide.md` |
| K3-62 | Spark Connect from a Workspace | User starts an interactive Spark session | Operator guide (grant access, service mesh, reference deployment) and user guide. The distribution has a CI test for it. | GA | `DOCS:components/workspaces/operator-guides/spark-connect.md`, `user-guides/running-spark.md` |
| K3-63 | Pod metadata or env for one Workspace | User sets a label or env var on one Workspace | `podMetadata.labels` and `.annotations` have `MaxProperties: 0` "until the security model for Workspace-level Pod metadata is defined". No env field, no init containers, no sidecars. | absent (issue #1607) | `workspace_types.go` |
| K3-64 | SSH or other non-HTTP ports | User connects a local IDE | `ImagePortProtocol` has one value, `HTTP`. A code comment says "Additional Cases would be added for SSH". | absent (issue #23, 13 votes) | `workspacekind_types.go` |

### 3.3 Central dashboard

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K3-65 | Dashboard shell | User moves between all apps in one page | Express server serves a Polymer single-page app. Each in-cluster app shows in an iframe (`iframe-container`). The dashboard URL of an app is `/_/<app path>`. | GA (v2.0.1) | `DASH:components/centraldashboard/public/components/` |
| K3-66 | Namespace selector and iframe protocol | The selected namespace applies to all apps | `library.js`: `postMessage` events `parent-connected`, `iframe-connected`, `namespace-selected`, `all-namespaces`. Setting `DASHBOARD_FORCE_IFRAME` makes an app that opens alone redirect to `/_/...`. | GA | `DASH:components/centraldashboard/public/library.js` |
| K3-67 | Menu configuration | Administrator adds, removes and orders sidebar links | ConfigMap (`dashboard-config` in v2) with key `links`: `menuLinks[]` (`type: item` or `section`, `link`, `text`, `icon`, `items[]`), `externalLinks[]`, `quickLinks[]`, `documentationItems[]`. `{ns}` in a link becomes the active namespace. Key `settings` holds flags. | GA | `DOCS:components/central-dash/customize.md`; `DASH:components/centraldashboard/app/k8s_service.ts` |
| K3-68 | Home page | User sees quick links, recent notebooks, recent pipelines, documents and namespace events | Cards (`notebooks-card`, `pipelines-card`) and `GET /api/activities/:namespace`. | GA | `DASH:components/centraldashboard/app/api.ts` |
| K3-69 | Resource charts | User sees node and pod CPU and memory | `GET /api/metrics/:type` with type `node`, `podcpu` or `podmem` and an interval (default `Last15m`). Back end: Prometheus (`PROMETHEUS_URL`) or Stackdriver. | GA | `DASH:components/centraldashboard/app/api.ts`, `prometheus_metrics_service.ts` |
| K3-70 | Registration flow | A new user creates a profile at first login | Env `REGISTRATION_FLOW` (code default `true`, manifest default `false`). The page calls `POST /api/workgroup/create`. The user becomes the owner. | GA | `DASH:components/centraldashboard/app/server.ts`, `manifests/kustomize/base/params.env` |
| K3-71 | Manage contributors page | An owner shares a namespace | Adds and removes contributors (edit). v2.0.1 adds viewers. | GA | `DASH:` release notes v2.0.1; `app/api_workgroup.ts` |
| K3-72 | Workgroup API | The UI reads and changes membership | Under `/api/workgroup`: `GET /exists`, `POST /create`, `GET /env-info`, `DELETE /nuke-self`, `GET /get-all-namespaces`, `GET /get-contributors/:namespace`, `POST /add-contributor/:namespace`, `POST /add-viewer/:namespace`, `DELETE /remove-contributor/:namespace`, `DELETE /remove-viewer/:namespace`. It calls KFAM. | GA | `DASH:components/centraldashboard/app/api_workgroup.ts` |
| K3-73 | Third-party app in the dashboard | Administrator adds a custom app | Create a `VirtualService` on `kubeflow/kubeflow-gateway` with a path prefix, add a `menuLinks` item. The app gets the header `kubeflow-userid`. The app must accept traffic from the gateway only. | GA | `DOCS:components/central-dash/customize.md` |
| K3-74 | Logout and self metrics | User signs out; administrator scrapes the dashboard | Logout button goes to `LOGOUT_URL`. `/prometheus/metrics` when `COLLECT_METRICS=true`. `/healthz`, `/debug`. | GA | `DASH:components/centraldashboard/app/server.ts`, `metrics.ts` |

### 3.4 Profiles, namespaces and access

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K3-75 | `Profile` custom resource | Administrator declares a tenant | Cluster-scoped, `kubeflow.org/v1` (storage) and `v1beta1`. `spec.owner` (`rbacv1.Subject`), `spec.plugins[]`, `spec.resourceQuotaSpec`. `status.conditions[]`. The profile name is the namespace name. | GA | `DASH:components/profile-controller/api/v1/profile_types.go` |
| K3-76 | Profile controller | A tenant namespace gets all its standard objects | Creates: Namespace (annotation `owner`, label `istio-injection=enabled`, default labels); `AuthorizationPolicy` `ns-owner-access-istio`; ServiceAccounts `default-editor` (bound to `kubeflow-edit`) and `default-viewer` (bound to `kubeflow-view`); RoleBinding `namespaceAdmin` (owner to `kubeflow-admin`); ResourceQuota `kf-resource-quota`. A finalizer revokes plugins on delete. | GA | `DASH:components/profile-controller/controllers/profile_controller.go` |
| K3-77 | Namespace ownership guard | A profile cannot capture a namespace of another owner | If the namespace exists and its `owner` annotation is not the profile owner, the controller sets a failed condition and stops. | GA | same file |
| K3-78 | Default namespace labels | Administrator sets labels for all tenant namespaces | YAML file `/etc/profile-controller/namespace-labels.yaml`. A file watcher starts a new reconcile on change. | GA | same file (`readDefaultLabelsFromFile`, `SetupWithManager`) |
| K3-79 | Cloud identity plugins | A namespace gets a cloud identity | Plugin kinds `WorkloadIdentity` (GCP) and `AwsIamForServiceAccount`. Each has `ApplyPlugin` and `RevokePlugin`. | GA | `DASH:components/profile-controller/controllers/plugin_workload_identity.go`, `plugin_iam.go` |
| K3-80 | Resource quota for a tenant | Administrator limits CPU, memory, GPU and storage for a namespace | `spec.resourceQuotaSpec` is a Kubernetes `ResourceQuotaSpec`. Non-empty `hard` creates or updates `kf-resource-quota`. Empty deletes it. | GA | `profile_controller.go` |
| K3-81 | KFAM REST API | The dashboard manages profiles and bindings | `POST /kfam/v1/profiles`, `DELETE /kfam/v1/profiles/{profile}`, `GET/POST/DELETE /kfam/v1/bindings`, `GET /kfam/v1/role/clusteradmin`, `/metrics`. The caller identity comes from the user header. | GA | `DASH:components/access-management/kfam/routers.go`, `api/swagger.yaml` |
| K3-82 | Contributor model | An owner gives edit or view access to a person | A contributor is a pair of objects in the namespace with the same name `user-<safe email>-clusterrole-<role>`: a `RoleBinding` to `kubeflow-<role>` and an Istio `AuthorizationPolicy` on the user header. Roles: `admin` (owner), `edit`, `view`. | GA | `DASH:components/access-management/kfam/bindings.go`; `DOCS:components/central-dash/profiles.md` |
| K3-83 | Aggregated ClusterRoles | Each component adds its permissions to three platform roles | `kubeflow-admin`, `kubeflow-edit`, `kubeflow-view` use `aggregationRule` on labels `rbac.authorization.kubeflow.org/aggregate-to-kubeflow-{admin,edit,view}: "true"`. Example: `kubeflow-workspaces-edit` carries the edit label. | GA | `KCD:common/kubeflow-roles/base/cluster-roles.yaml`; `NB2:.../manager/user_cluster_roles.yaml` |
| K3-84 | Cluster administrator list | Named users manage all profiles | KFAM flag `cluster-admin` (comma list). `isOwnerOrAdmin` gates binding and profile changes. | GA | `DASH:components/access-management/main.go`, `kfam/api_default.go` |
| K3-85 | `PodDefault` resource and webhook | Administrator or user injects env, volumes, tolerations and more into pods by label | `kubeflow.org/v1alpha1`, namespaced. `spec.selector` plus `env`, `envFrom`, `volumes`, `volumeMounts`, `initContainers`, `sidecars`, `serviceAccountName`, `automountServiceAccountToken`, `annotations`, `labels`, `tolerations`, `command`, `args`, `imagePullSecrets`, `desc`. A mutating webhook on Pod CREATE applies each PodDefault whose selector matches. | GA (API `v1alpha1`) | `DASH:components/poddefaults-webhooks/pkg/apis/settings/v1alpha1/poddefault_types.go` |
| K3-86 | PodDefault merge rules | Predictable result when two sources set the same item | The webhook detects conflicts for env, volume mounts, volumes, containers, tolerations and map keys. It marks each applied PodDefault with annotation `poddefault.admission.kubeflow.org/poddefault-<name>=<resourceVersion>`. Annotation `poddefault.admission.kubeflow.org/exclude: "true"` skips a pod. `failurePolicy` is `Fail`. | GA | `DASH:components/poddefaults-webhooks/main.go`, `README.md` |
| K3-87 | Access by group | Share a namespace with an IdP group | The gateway sets `kubeflow-groups`. The profile and KFAM policies use the user header only. | absent (`kubeflow/dashboard#308` open) | `KCD:common/oauth2-proxy/components/istio-external-auth/requestauthentication.dex-jwt.yaml` |

### 3.5 Authentication and multi-tenancy

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K3-88 | One entry point with path routes | User reaches all apps on one host | Istio ingress gateway + `Gateway` `kubeflow-gateway` + one `VirtualService` for each app, host `*`, match by URI prefix. | GA | `KCD:common/istio/kubeflow-istio-resources/base` |
| K3-89 | Browser login (OIDC) | User signs in one time for all apps | oauth2-proxy is an Istio `envoyExtAuthzHttp` provider. An `AuthorizationPolicy` with `action: CUSTOM` applies to requests where `request.headers[authorization]` is absent, except `/dex/*` and `/oauth2/*`. oauth2-proxy answers 200 (`upstreams = ["static://200"]`) and returns the header `authorization`. Paths `/api/`, `/apis/`, `^/ml_metadata` get 401, not a redirect. | GA (since Kubeflow 1.9) | `KCD:common/oauth2-proxy/base/oauth2_proxy.cfg`, `components/istio-external-auth/` |
| K3-90 | Identity broker | Administrator connects LDAP, GitHub, Google, Microsoft, OIDC, SAML or GitLab | Dex in namespace `auth`, issuer `/dex`, Kubernetes storage, static client for oauth2-proxy, static password user by default. Connectors are YAML in the Dex ConfigMap. | GA | `KCD:README.md` (Dex section), `common/dex` |
| K3-91 | JWT check and identity headers | Each backend gets a trusted user name | `RequestAuthentication` `dex-jwt` on the gateway: issuer `http://dex.auth.svc.cluster.local:5556/dex`, `fromHeaders: Authorization Bearer`, `outputClaimToHeaders`: `email` to `kubeflow-userid`, `groups` to `kubeflow-groups`, `forwardOriginalToken: true`. | GA | `KCD:common/oauth2-proxy/components/istio-external-auth/requestauthentication.dex-jwt.yaml` |
| K3-92 | Deny without a verified token | No anonymous request passes the gateway | `AuthorizationPolicy` `istio-ingressgateway-require-jwt`, `action: DENY`, `notRequestPrincipals: ["*"]`, exempt paths `/dex/*`, `/dex/**`, `/oauth2/*`. | GA | same directory |
| K3-93 | Machine tokens | A CI job or a script calls the APIs without a browser | A second `RequestAuthentication` (`m2m-token-issuer`) trusts the Kubernetes ServiceAccount token issuer. Claim `sub` becomes `kubeflow-userid`. Overlays: `m2m-dex-only`, `m2m-dex-and-kind`, `m2m-dex-and-eks`. Component `cluster-jwks-proxy` serves the cluster keys. Example: `kubectl create token default-editor`. | GA | `KCD:common/oauth2-proxy/components/istio-m2m/`, `overlays/` |
| K3-94 | Namespace network authorization | Only the owner, contributors and in-namespace workloads reach a tenant workload | `ns-owner-access-istio` allows: user header equal to the owner and source principal the ingress gateway or `ml-pipeline-ui`; source namespace equal to the profile; paths `/healthz`, `/metrics`, `/wait-for-drain`; GET `*/api/kernels` from the notebook controller. Each contributor has one more policy. | GA | `DASH:components/profile-controller/controllers/profile_controller.go` (`getAuthorizationPolicy`) |
| K3-95 | API authorization through Kubernetes RBAC | One permission model for UI and kubectl | Backends make `SubjectAccessReview` with the header user. Pipelines also makes `TokenReview` for bearer tokens. | GA | `KCD:common/oauth2-proxy/README.md`; K3-23, K3-50 |
| K3-96 | Service mesh modes | Administrator selects sidecar, CNI or ambient | Default: Istio with CNI and native sidecars. Overlays: `gke`, `ambient`, `ambient-oauth2-proxy`, `insecure` (no CNI). A mesh-wide `Sidecar` resource prunes egress routes to save memory. | GA (ambient: overlays exist, issue #2676 still open) | `KCD:common/istio/README.md` |
| K3-97 | Network policies | Namespaces accept only expected traffic | `default-allow-same-namespace` and per-service policies in `kubeflow`, `kubeflow-system`, `istio-system`, `oauth2-proxy`. | GA | `KCD:common/kubeflow-namespace/base`, `common/istio/istio-namespace/base` |
| K3-98 | Identity provider without Dex | Administrator connects oauth2-proxy to Azure, Keycloak or another OIDC provider | Patch the oauth2-proxy config (issuer, scopes) and add a `RequestAuthentication` for the new issuer. | GA | `KCD:common/oauth2-proxy/README.md` |
| K3-99 | Session settings | Administrator controls session length | Cookie `oauth2_proxy_kubeflow`, `cookie_expire = "24h"`, `cookie_refresh = 0`, `code_challenge_method = "S256"`, `skip_provider_button = false`, `prompt = "none"`. | GA | `KCD:common/oauth2-proxy/base/oauth2_proxy.cfg` |
| K3-100 | Secure cookies | Web apps reject plain HTTP outside localhost | The web apps set secure cookies. HTTP on a real host name fails unless `APP_SECURE_COOKIES=false` in each app. | GA | `KCD:README.md` ("NodePort / LoadBalancer / Ingress") |

### 3.6 Installation, distribution and project process

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K3-101 | Install with one command | Administrator installs the full platform | `while ! kustomize build example \| kubectl apply --server-side --force-conflicts -f -; do sleep 20; done`. `example/kustomization.yaml` lists all components. The loop is necessary because CRDs must exist before custom resources. | GA | `KCD:README.md`, `example/kustomization.yaml` |
| K3-102 | Install one component at a time | Administrator selects a subset | One script for each component in `tests/` (the same scripts that CI runs). Removal of components lets the platform fit 4 to 8 GB of memory and 2 to 4 cores. | GA | `KCD:README.md` |
| K3-103 | Helm charts | Administrator installs with Helm | Charts in `experimental/helm/`, generated to be 1:1 with the Kustomize output, with comparison tests. | preview (experimental) | `KCD:experimental/helm`; release notes 26.10.0 |
| K3-104 | Version and resource matrix | Administrator plans capacity | README table with upstream revision, CPU, memory and PVC storage for each component. Total at `master`: 4377 millicores, 12316 Mi, 65 GB. Recommended host: 16+ GB RAM, 8 cores. | GA | `KCD:README.md` |
| K3-105 | Upgrade | Administrator moves to a new release | Apply the new manifests again through personal Kustomize overlays. Read "Version-Specific Upgrade Notes". Delete objects by hand when an immutable field changed. Prune old objects by label. No automatic path check (issue #3523). | GA (manual) | `KCD:README.md` ("Upgrading and Extending") |
| K3-106 | Air-gapped install | Administrator installs with no internet | Get the image list from the scan script, mirror the images, replace the references with Kustomize or a Kyverno policy. | GA (manual) | `KCD:README.md` (FAQ) |
| K3-107 | Default user and profile | A new install is usable at once | Dex static user `user@example.com` / `12341234` (bcrypt hash in Secret `dex-passwords`), profile `kubeflow-user-example-com`. | GA | `KCD:README.md` |
| K3-108 | Calendar releases | Users know when releases come | Format `YY.MM[.PATCH]`, two base releases each year, 16-week cycle, feature freeze in week 9, `rc.1` mandatory. Best-effort support for about six months. | GA | `KCD:releases/kubeflow-community-distribution-release-handbook.md` |
| K3-109 | Upstream synchronization | Maintainers keep components current | One script for each component in `scripts/` copies upstream manifests into `applications/<x>/upstream`. Direct edits of `upstream` paths are forbidden. | GA | `KCD:scripts/`, `AGENTS.md` |
| K3-110 | Image vulnerability scan | Administrator sees CVEs for each image | GitHub Action with OSV-Scanner (moved from Trivy in 26.10). | GA | `KCD:README.md` ("Security") |
| K3-111 | Packaged distributions | Buyer gets a vendor-supported install | See Section 4.7. The community does not certify them. | GA | `DOCS:started/installing-kubeflow/index.md` |
| K3-112 | kfctl and KfDef | (Old) CLI that installed Kubeflow from a `KfDef` file | Repository archived on 2023-08-17. Raw Kustomize replaced it. | deprecated (archived) | `COMM:subprojects/PROJECTS.md`; `kubeflow/kfctl` README |
| K3-113 | ARM64 | Run on arm64 servers or Apple silicon | Some images have no `linux/arm64` build. Tracked in #2745 and a GSoC 2026 project. | preview (partial) | `KCD:README.md` |
| K3-114 | Ray integration | Run Ray clusters in the platform | KubeRay operator overlay in `experimental/ray`, commented out in the example. | preview (experimental) | `KCD:example/kustomization.yaml` |
| K3-115 | `kubeflow/testing` | Subprojects share CI code | Shared GitHub Actions and scripts (for example the license header check). | GA | `kubeflow/testing` README |
| K3-116 | `kubeflow/internal-acls` | Maintainers manage org membership as code | `org.yaml` for the GitHub organization and Google Groups files; a PR adds a member. | GA | `kubeflow/internal-acls` README |
| K3-117 | Governance and proposals | Contributors change the project in a known process | CNCF project. Steering Committee, Outreach Committee, Distribution Committee, Working Groups. Design changes are KEPs in `COMM:proposals/`. Subprojects have maturity levels (graduated, incubating, experimental, deprecated, archived). | GA | `DOCS:about/governance.md`; `COMM:subprojects/PROJECTS.md` |
| K3-118 | Agent and GenAI direction | AI agents operate the platform | New Working Group "Agents" (MCP servers, `docs-agent`, a semantic layer operator). Kubeflow MCP Server exposes Trainer operations as MCP tools. | preview (experimental subprojects) | `COMM:wg-agents/charter.md`; `DOCS:components/mcp-server` |

## 4. User-facing surface

### 4.1 Custom resources

| Kind | Group/version | Scope | Short name | Owner |
|---|---|---|---|---|
| `Workspace` | `kubeflow.org/v1beta1` | namespaced | `ws` | Workspace controller |
| `WorkspaceKind` | `kubeflow.org/v1beta1` | cluster | `wsk` | Workspace controller |
| `Notebook` | `kubeflow.org/v1`, `v1beta1`, `v1alpha1` | namespaced | | Notebook controller |
| `Tensorboard` | `tensorboard.kubeflow.org/v1alpha1` | namespaced | | Tensorboard controller |
| `PVCViewer` | `kubeflow.org/v1alpha1` | namespaced | | PVCViewer controller |
| `Profile` | `kubeflow.org/v1`, `v1beta1` | cluster | | Profile controller |
| `PodDefault` | `kubeflow.org/v1alpha1` | namespaced | | PodDefaults webhook |

`kubectl get ws` shows the columns State, Kind, Image Config, Pod Config. `kubectl get wsk` shows Workspaces, Deprecated, Hidden.

### 4.2 `Workspace` fields (all of them)

- `spec.paused` (bool, default false)
- `spec.displayName` (1 to 128 chars, optional)
- `spec.kind` (WorkspaceKind name; immutable: CEL rule `self == oldSelf`)
- `spec.podTemplate.podMetadata.labels`, `.annotations` (present, but `MaxProperties: 0`)
- `spec.podTemplate.volumes.home` (PVC name, optional)
- `spec.podTemplate.volumes.data[]`: `pvcName`, `mountPath` (pattern `^/[^/].*$`), `readOnly` (default false). List key: `mountPath`.
- `spec.podTemplate.volumes.secrets[]`: `secretName`, `mountPath`, `defaultMode` (0 to 511, default 420). List key: `mountPath`.
- `spec.podTemplate.options.imageConfig`, `.podConfig` (option ids, 1 to 256 chars)
- `status.state`, `status.stateMessage`
- `status.pendingRestart`
- `status.lastRunningTime`, `status.pauseTime` (UNIX epoch in milliseconds; 0 means "not set")
- `status.activity.lastActivity`, `.lastUpdate`, `.lastProbe` (`startTime`, `endTime`, `result` = `Success`, `Failure` or `Timeout`, `message`), `.rules.pauseWorkspace.eligibleAfter`
- `status.podTemplateOptions.imageConfig`, `.podConfig`: `desired`, `redirectChain[]` (`source`, `target`)
- `status.podTemplatePod`: `name`, `uid`, `nodeName`, `serviceAccountName`, `containers[]`, `initContainers[]`
- `status.podTemplateStatefulSet`: `name`, `uid`

### 4.3 `WorkspaceKind` fields (all of them)

- `spec.spawner`: `displayName`, `description`, `hidden`, `deprecated`, `deprecationMessage`, `icon`, `logo`. Each asset: `url` or `configMap` (`name`, `namespace`, `key`, `mediaType` = `image/svg+xml`).
- `spec.activityRules[]`: `config.secondsSinceActive`, `config.minRunningSeconds`, `match[]` (`matchNamespace.selector` or `matchPodConfig.selector`), `effect.pauseWorkspace`.
- `spec.filterRules[]`: `scope`, `effect.ui.hide`, `effect.api.hide`, `effect.api.deny`, `effect.api.denyMessage.text`, `match[]` (`matchNamespace`, `matchImageConfig` or `matchPodConfig`, each a label selector).
- `spec.podTemplate.podMetadata` (labels, annotations) (mutable)
- `spec.podTemplate.statefulSetMetadata` (labels, annotations) (mutable)
- `spec.podTemplate.serviceAccount.clusterRoles[].name`, `.metadata` (labels, annotations) (mutable)
- `spec.podTemplate.activityProbe`: `minProbeIntervalSeconds`, `probeIntervalSeconds`, `podExec.timeoutSeconds`, `podExec.script` (mutable)
- `spec.podTemplate.podSpec`: `schedulerName`, `securityContext`, `extraVolumes[]`, `mainContainer` (`securityContext`, `startupProbe`, `livenessProbe`, `readinessProbe`, `extraEnv[]`, `extraVolumeMounts[]`) (mutable)
- `spec.podTemplate.volumeMountPaths.home` (not mutable)
- `spec.podTemplate.ports[]`: `id` (IANA service name, max 15 chars), `protocol` (`HTTP`), `defaultDisplayName`, `httpProxy.removePathPrefix`, `httpProxy.requestHeaders.set`, `.add`, `.remove`
- `spec.podTemplate.options.imageConfig.spawner.default`, `.values[]` (`id`, `spawner`, `redirect`, `spec.image`, `spec.imagePullPolicy`, `spec.ports[]`)
- `spec.podTemplate.options.podConfig.spawner.default`, `.values[]` (`id`, `spawner`, `redirect`, `spec.affinity`, `.nodeSelector`, `.tolerations`, `.resources`, `.schedulerName`, `.podMetadata`, `.statefulSetMetadata`, `.extraEnv`)
- Option `spawner`: `displayName`, `description`, `labels[]` (max 32, `key`, `value`), `hidden`
- `status.workspaces`, `status.podTemplateOptions.imageConfig[]`, `.podConfig[]` (`id`, `workspaces`), `status.spawnerIcon`, `status.spawnerLogo` (`sha256`, `configMap.errorType` = `NotFound`, `KeyNotFound` or `Other`, `configMap.errorMessage`)

### 4.4 REST APIs

Workspaces backend, prefix `/api/v1` (source: `NB2:workspaces/backend/openapi/swagger.json`):

- `GET /healthcheck`
- `GET /namespaces`
- `GET /workspaces`; `GET /workspaces/{namespace}`; `POST /workspaces/{namespace}`
- `GET`, `PUT`, `DELETE /workspaces/{namespace}/{name}`
- `POST /workspaces/{namespace}/{name}/actions/pause`
- `GET /workspaces/{namespace}/{name}/podtemplate/details`
- `GET /workspaces/{namespace}/{name}/podtemplate/logs/batch`
- `GET /workspaces/{namespace}/{name}/podtemplate/resources`
- `GET`, `POST /workspacekinds`; `GET`, `PUT`, `DELETE /workspacekinds/{name}`
- `GET /workspacekinds/{name}/assets/icon`, `/assets/logo`
- `POST /workspacekinds/{name}/podtemplate/options/listvalues`
- `GET /storageclasses`
- `GET`, `POST /persistentvolumeclaims/{namespace}`; `DELETE /persistentvolumeclaims/{namespace}/{name}`
- `GET`, `POST /secrets/{namespace}`; `GET`, `PUT`, `DELETE /secrets/{namespace}/{name}`
- `GET /swagger/*` (optional)

Write models: `WorkspaceCreate` (`name`, `kind`, `displayName`, `paused`, `podTemplate`), `WorkspaceUpdate` (`displayName`, `paused`, `podTemplate`, `revision`). List item: `name`, `namespace`, `workspaceKind`, `displayName`, `paused`, `pausedTime`, `lastRunningTime`, `state`, `stateMessage`, `podTemplate`, `activity`, `services`, `audit`.

Notebooks v1 web apps (Flask; each app has its own URL prefix on the gateway):

- Common: `/api/namespaces`, `/api/storageclasses`, `/api/storageclasses/default`, `/healthz/liveness`, `/healthz/readiness`, `/info`
- Jupyter: `/api/config`, `/api/gpus`, `/api/namespaces/<ns>/notebooks` (GET, POST), `/notebooks/<name>`, `/notebooks/<name>/events`, `/notebooks/<name>/pod`, `/notebooks/<name>/pod/<pod>/logs`, `/poddefaults`, `/pvcs`
- Volumes: `/api/namespaces/<ns>/pvcs` (GET, POST), `/pvcs/<name>` (GET, DELETE), `/pvcs/<name>/events`, `/pvcs/<name>/pods`, `/viewers` (POST), `/viewers/<viewer>` (DELETE)
- TensorBoards: `/api/namespaces/<ns>/tensorboards` (GET, POST), `/poddefaults`, `/pvcs`

KFAM: see K3-81. Dashboard: `/api/metrics`, `/api/metrics/:type`, `/api/namespaces`, `/api/activities/:namespace`, `/api/dashboard-links`, `/api/dashboard-settings`, `/api/workgroup/*` (K3-72), `/healthz`, `/debug`, `/prometheus/metrics`.

### 4.5 CLI and SDK

- There is no CLI for this layer. Users and administrators use `kubectl` and `kustomize`. `kfctl` is archived.
- There is no SDK for Notebooks or Workspaces. The Kubeflow SDK (`kubeflow/sdk`, incubating) covers Trainer and other subprojects.
- The Workspaces backend is the only programmatic API, and its README says it is not stable.

### 4.6 UI pages

- Dashboard: Home, Manage Contributors, registration page, namespace selector, logout.
- Workspaces: Workspaces list; create/edit wizard; details drawer (overview, activity, logs, pod template); WorkspaceKinds list, summary, create/edit form and YAML editor (administrator); debug settings.
- Notebooks v1 (optional in 26.10): Notebooks list and "New Server" form; Volumes list; TensorBoards list.
- Other apps that the dashboard links (not in this area): Pipelines (Pipelines, Experiments, Runs, Recurring Runs, Artifacts, Executions), Katib Experiments, KServe Endpoints, Model Registry / Hub.

### 4.7 Packaged distributions (from the docs table, with the version that each shortcode states)

| Maintainer | Distribution | Kubeflow version | Target |
|---|---|---|---|
| Canonical | Charmed Kubeflow | 1.11.0 | Multiple |
| prokube.ai | prokube MLOps | 26.03.1 | Multiple Kubernetes distributions |
| Microsoft Azure | kubeflow-aks | 26.03.1 | AKS |
| Nutanix | (Nutanix manifests) | 1.10.0 | Nutanix Kubernetes Platform |
| QBO GPU Cloud | | 1.10.0 | QBO Kubernetes Engine |
| Red Hat | Open Data Hub | 26.03.1 | OpenShift |

The 2023 survey named AWS (28%) and Google Cloud (17%) as the top distributions. They are not in the 2026 table.

### 4.8 What a full platform install deploys (KCD `master`, `example/kustomization.yaml`)

| Component | Revision | CPU (m) | Memory (Mi) | PVC (GB) |
|---|---|---|---|---|
| Trainer | v2.4.0 | 8 | 143 | 0 |
| Kubeflow Notebooks v1 (optional) | v1.11.1 | 43 | 806 | 0 |
| Kubeflow Dashboard (dashboard, profiles + KFAM, PodDefaults) | v2.0.1 | 10 | 302 | 0 |
| Katib (deprecated 2026-11-01) | v0.19.0 | 13 | 476 | 10 |
| KServe UI | v1.1.1 | 6 | 259 | 0 |
| KServe | v0.21.0 | 600 | 1200 | 0 |
| Kubeflow Pipelines (SeaweedFS is the default artifact store) | 2.18.2 | 970 | 3552 | 35 |
| Kubeflow Hub (Model Registry in each profile + Model Catalog) | v0.3.18 | 510 | 2112 | 20 |
| Spark Operator | 2.6.0 | 9 | 41 | 0 |
| Istio | 1.32.0 | 750 | 2364 | 0 |
| Knative Serving (Eventing optional) | v1.24.0 | 1450 | 1038 | 0 |
| cert-manager | 1.21.3 | 3 | 128 | 0 |
| Dex | 2.46.1 | 3 | 27 | 0 |
| OAuth2-Proxy | 7.15.6 | 3 | 27 | 0 |
| Total | | 4377 | 12316 | 65 |

Workspaces v2.0.0 is in the default install, but the README matrix has no row for it. The release 26.10.0 notes list slightly older patch versions (for example Istio 1.31.3, Pipelines 2.18.0, Spark Operator 2.5.2). Namespaces in a default install: `cert-manager`, `istio-system`, `auth`, `oauth2-proxy`, `knative-serving`, `kubeflow`, `kubeflow-system`, `kserve`, `kubeflow-workspaces`, `kubeflow-user-example-com`.

### 4.9 Kubeflow projects and add-ons that the docs list

Subprojects (`COMM:subprojects/PROJECTS.md`, `DOCS:started/installing-kubeflow/index.md`):

- Graduated: Kubeflow Hub (model registry and catalog, was "Model Registry"); Kubeflow Notebooks (IDEs on Kubernetes); Kubeflow Pipelines (container workflow authoring and orchestration); Kubeflow Spark Operator (Spark applications as custom resources); Kubeflow Trainer (distributed training and LLM fine-tuning; its `OptimizationJob` covers hyperparameter tuning).
- Incubating: Kubeflow Kale (annotated Jupyter notebooks become Pipelines); Kubeflow SDK (one Python API across subprojects).
- Experimental: Kubeflow Docs Agent; Kubeflow MCP Server (Trainer operations as MCP tools); Kubeflow MCP Spark History Server; Kubeflow MLflow Integration (KEP-897, experiment tracking); Kubeflow Semantic Operator.
- Deprecated: Kubeflow Katib (AutoML; deprecated 2026-11-01, archive date 2027-11-01).
- Archived: Pipelines on Tekton (2025-07-30); Chainer Operator, FATE Operator, Kubebench, KFServing LTS (2024-08-09); Fairing, kfctl (2023-08-17); PyTorch Operator (2022-09-19); MXNet Operator, XGBoost Operator (2022-02-01); Caffe2 Operator (2021-12-01).

Ecosystem projects, not governed by Kubeflow (`COMM:ecosystem/PROJECTS.md`):

- Elyra: JupyterLab extension with a visual pipeline editor that runs on Kubeflow Pipelines.
- Feast: feature store (offline and online stores, vector search).
- KServe: model inference on Kubernetes (was KFServing until September 2021).
- OGX (was Llama Stack): OpenAI-compatible API layer for agent applications.

Other external software that the platform install or docs name: Istio, Knative, cert-manager, Dex, oauth2-proxy, Argo Workflows (inside Pipelines), SeaweedFS (artifact store; MinIO until 1.10), JobSet (inside Trainer), KubeRay (experimental), Keycloak (documented IdP), Kyverno (documented workaround tool), Prometheus and metrics-server (optional), TensorBoard, Milvus (in the RAG example through Feast).

## 5. Semantics that a re-implementation must get right

### 5.1 Identity and trust chain

- The identity of a request is one header. The gateway sets it from a verified token: "This will unpack the JWTs issued by dex into the expected headers" (`requestauthentication.dex-jwt.yaml`).
- The gateway must overwrite the groups header even when the token has no groups: "we need to ensure that any groups header provided by the request is overwritten to avoid users passing a valid JWT with `kubeflow-groups` header to impersonate other users" (`istio-m2m/requestauthentication.yaml`).
- oauth2-proxy handles only requests with no `Authorization` header: "Use OAuth2-Proxy to authenticate only requests without an `Authorization` header. This is because we use RequestAuthentication to authenticate requests with an `Authorization` header."
- A backend must accept the header only from the gateway. The docs say: "To ensure that this header is not spoofed, you should ensure that the application is ONLY accessible from the Kubeflow Istio Gateway" (`customize.md`). The namespace policy enforces this with `source.principals` = gateway ServiceAccount.
- API-style paths must get 401, not a login redirect: "this prevents background requests being redirected to the login page, and the accumulation of CSRF cookies" (`oauth2_proxy.cfg`).
- Cookie life must not exceed token life: "If set to 168h (default oauth2-proxy), Istio will not be able to use the JWT after 24h, but oauth2-proxy will still consider the cookie valid."

### 5.2 Authorization

- Each API call is checked as (user, verb, group, version, resource, namespace). The v1 web apps do this in `ensure_authorized`. The v2 backend does it through `ResourcePolicy.AttributesFor`.
- The v2 backend caches results: `allowCacheTTL = 10 * time.Second`, `denyCacheTTL = 10 * time.Second`. A revoked right can stay valid for 10 s.
- A contributor needs two objects: a `RoleBinding` (API rights) and an `AuthorizationPolicy` (network rights). "Profile contributors are defined by the presence of specific RoleBinding and AuthorizationPolicy resources in the profile namespace" (`profiles.md`).
- Binding name: lower case of `<user kind>-<user name>-<roleRef kind>-<roleRef name>`, each run of non-alphanumeric characters replaced by `-` (`getBindingName`). KFAM maps `edit` to `kubeflow-edit` and back.
- Only the owner or a cluster administrator changes bindings (`isOwnerOrAdmin`).
- Profile delete deletes the namespace and all that is in it. "WARNING: Never delete the `Profiles` CRD; it would delete every profile namespace."
- Namespace takeover is refused: "namespace already exist, but not owned by profile creator".

### 5.3 Workspace option resolution and restarts

- The controller follows `redirect.to` from the selected option to the end of the chain. It records the chain. It fails on a cycle ("has a circular redirect") or a missing target.
- The pod always uses the option in `spec`, not the redirect target. `pendingRestart` is true "if any `spec.podTemplate.options` have a redirect and so will be patched on the next restart". The sample kind says: "users must explicitly update their Workspace via the API to apply redirects".
- Option `spec` is frozen while used: error text "imageConfig value %q is in use and cannot be changed" and "... cannot be removed". The administrator must "create a new pod config value and redirect the old one to it".
- Mutable kind fields (pod metadata, probes, `extraEnv`, security context) change the StatefulSet template. The StatefulSet uses the `OnDelete` strategy "so that the StatefulSet will never delete a pod during a template update". The controller then deletes the pod itself with UID and resourceVersion preconditions.
- Metadata precedence: "Workspace > podConfig > WorkspaceKind (later copies win on key conflicts)"; controller labels win over all.
- Scheduler name: the pod option wins over the kind.

### 5.4 Workspace state derivation (order matters)

From `generateWorkspaceState`:

1. StatefulSet generation not observed: `Pending` (requeue 5 s).
2. No pod and `paused`: `Paused`.
3. No pod and a StatefulSet warning event: `Error`.
4. No pod: `Pending` (requeue 15 s).
5. Pod has a deletion timestamp: `Terminating`.
6. Pod revision label differs from `updateRevision`: `Pending`.
7. Pod not scheduled with reason `Unschedulable`, `SchedulingGated` or `SchedulerError`: `Error`.
8. Pod phase `Running` and `Ready`: `Running`.
9. Main container waits with `CrashLoopBackOff` or `ImagePullBackOff`: `Error`.
10. Last pod warning event exists: `Error`.
11. Phase `Pending`: `Pending` (requeue 15 s). Phase `Running` but not ready: `Pending` (requeue 60 s). Phase `Failed`: `Error`. Else `Unknown` (requeue 5 min).

`stateMessage`: "WARNING: this field is NOT FOR MACHINE USE, subject to change without notice".

### 5.5 Activity probe and automatic pause

- Probe contract (CRD comment): the script "must start with a shebang", "must exit with a 0 status code. A non-zero exit code is treated as a probe failure (Workspaces with failing probes are not paused)".
- Output rules (`parsePodExecOutput`): empty output or `{}` means active now; `has_activity: true` means active now; `has_activity: false` means inactive, keep `lastActivity`; only `last_activity` means inactive since that time. "If both fields are present, `has_activity` takes precedence".
- The controller does not check the reported time: "the probe result unconditionally overwrites this timestamp (the controller does not validate monotonicity or clamp to wall-clock time)".
- A pause needs a fresh successful probe in the same reconcile: "A Workspace is only ever paused immediately after a fresh, successful probe confirms it is still inactive". So "a Workspace may keep running for up to ~probeIntervalSeconds AFTER it first becomes eligible".
- Timing: next probe after `probeIntervalSeconds` on success, after `minProbeIntervalSeconds` on failure. Only `Running` Workspaces are probed.
- Rules: "evaluated sequentially from top to bottom (first-match-wins semantics) independently for each configured effect type". `pauseWorkspace` is tri-state: "Both `true` and `false` terminate evaluation for that effect type. Only `nil` causes fallthrough". "at most one catch-all rule is allowed per effect type, and it must be the last rule".
- `secondsSinceActive` minimum is 16 "to prevent thrashing and pausing workspaces prematurely during startup or transient connection drops". `minRunningSeconds` uses `status.lastRunningTime`.
- The pause is a merge patch of `spec.paused` only, after the status update, "to avoid clobbering any concurrent spec modifications".
- The probe needs `/bin/sh`, `cat`, `chmod` and `rm` in the image. The script goes in through stdin to a random path `/tmp/.ws-activity-probe-<hex>.json.script`.

### 5.6 Filter rules

- "firewall-style (first-match-wins)". "The first rule whose scope matches the target AND all of whose match conditions are satisfied determines the result; no further rules are considered. If no rule matches, the non-restrictive zero-value result is returned."
- Missing context is not a match: "A nil label map means the corresponding context was NOT provided in the request, so any match condition that requires it is treated as non-matching (conservative: don't hide or deny without full context)."
- `ui.hide` is a hint (the API still returns the item). `api.hide` removes the item from the response. `api.deny` returns the item but rejects a create or update that selects it.
- "The controller does NOT evaluate or act on these rules". So a Workspace made with `kubectl` skips the filter rules. Only the backend enforces them.

### 5.7 URL and container contract

- v1 path: `/notebook/<namespace>/<name>/`; env `NB_PREFIX` has the same value without the last slash.
- v2 path: `/workspace/connect/<namespace>/<workspace>/<portId>/`. `removePathPrefix: true` rewrites to `/`; "this only works if the application serves RELATIVE URLs for its assets".
- Duplicate port numbers in one image option are an error ("duplicate port number %d in imageConfig").
- Image contract: see K3-25. Packages that a user installs outside a PVC path are lost at pod restart.
- Resource name limits: StatefulSet name prefix is cut so that the name fits 52 chars; Service and VirtualService 63.

### 5.8 Notebooks v1 culling

- Idle rule: `time.Now().After(LastActivity.Add(CULL_IDLE_TIME minutes))`.
- Last activity: if at least one kernel is not `idle`, last activity is now. If all are idle, it is the newest kernel `last_activity`. If the GET fails or there are zero kernels, the value does not change.
- A stopped Notebook loses the two culling annotations. They start again at the next start.

### 5.9 Workspace API consistency

- Update needs the `revision` of the last read; conflict is HTTP 409 ("Current workspace revision is newer than provided").
- `kind` cannot change after create.
- A WorkspaceKind with users cannot be deleted (HTTP 409, reason `Conflict`).
- The ServiceAccount "is created and owned by the Workspace, and is stable for its lifetime". Its name has a random suffix, so `status.podTemplatePod.serviceAccountName` reports it.
- If a Workspace is deleted and created again with the same name, the controller adopts objects that still carry the old owner reference (`ReplaceWorkspaceAsController`).
- More than one owned StatefulSet, Service, ServiceAccount or VirtualService is an `Error` state ("Workspace owns multiple StatefulSets: ..."). The controller does not repair it.

### 5.10 PodDefault

- Applied on Pod CREATE only. A change to a PodDefault does not change running pods.
- The README warns: with `failurePolicy: Fail`, "any pod that is targeted by the AdmissionWebhook for mutation was effected and will fail to start" when the webhook is down.

## 6. Pain points

### 6.1 Survey results

- 2023 user survey (90 answers): biggest gaps are documentation (55%), tutorials (50%), installation (39%) and upgrades (39%). Biggest lifecycle gaps: model monitoring (45%), model registry (44%), initial setup (39%). 52% install from raw manifests. Users asked for Helm, a lighter install and an upgrade guide for each release. https://blog.kubeflow.org/kubeflow-user-survey-2023/
- 2023 survey free text asked for: TLS setup with raw manifests, onboarding of contributors, RBAC documentation, MLflow integration.
- 2026 SDK survey (30+ answers): top components are Pipelines, then Notebooks, then Trainer. VS Code and Jupyter are the main environments. Pain: manual GPU and resource setup, hard debug of distributed jobs, slow "build, push, run" loop. Top request: local test and debug (4.13 / 5). https://blog.kubeflow.org/kubeflow-sdk-user-survey-insights/
- The 2024 survey (KubeCon Paris) asked about goals, not components (https://github.com/kubeflow/community/issues/708). I found no published result for 2024 or 2025.

### 6.2 Issues by reactions

Community Distribution (`kubeflow/community-distribution`, all time):

- #3426 "Add opt-in observability stack" (19, closed 2026): https://github.com/kubeflow/community-distribution/issues/3426
- #2451 "Community feedback on Kubeflow complexity" (17): https://github.com/kubeflow/community-distribution/issues/2451
- #2216 "Upgrade guide" (14) and #2177 "Upgrade procedure" (13): https://github.com/kubeflow/community-distribution/issues/2216
- #2676 "Istio Ambient support" (11, open): https://github.com/kubeflow/community-distribution/issues/2676
- #2730 "Helm charts (KEP 831)" (8); older `kubeflow/kubeflow#3173` "helm chart" (42).
- #2910 "Enabling RBAC Based on User Groups" (6); #2745 arm64 (open); #3523 upgrade path checks (open); #2937 move the control plane to `kubeflow-system` (open); #3573 mesh-wide egress prune blocks the Model Registry UI with HTTP 403 (open); #3562 CI does not test profile namespaces with restricted Pod Security Standards (open).

Notebooks (`kubeflow/notebooks`):

- #71 "Delete Jupyter Notebook volume along with notebook deletion" (14, closed).
- #23 "Allow SSH access into Notebook Pods" (13, open): https://github.com/kubeflow/notebooks/issues/23
- #85 "Kubeflow Notebooks 2.0" (11): states the v1 problems. "resizing an existing notebook is effectively impossible right now"; users must know Kubernetes; an administrator cannot update images without breaking Notebooks; GPU setup needs several aligned pod settings.
- #93 culling for VS Code style notebooks (6); #83 culling ignores `api/terminals` (5).
- #1607 (2026-11-05) per-Workspace env, labels, init containers and sidecars are missing in v2: https://github.com/kubeflow/notebooks/issues/1607
- #1378 `CopyStatefulSetFields` "causes rolling restart loops and webhook conflicts" (open); #1011 non-admin users get 403 on the WorkspaceKinds page (open); v1 #1343 infinite status reconcile loop (fixed in v1.11.1).

Dashboard (`kubeflow/dashboard`):

- #51 propagate labels from Profile to namespace (7, open); #38 rewrite in Angular (4, open since 2021; `components/centraldashboard-angular` exists, its README has `wip-placeholder` sections, its status is unknown); #308 group-level access (open); #439 audit log of UI actions (open); #481 and #501 the profile controller does not store its `Failed` condition (open).

`kubeflow/kubeflow` has zero open issues now (the repository is a gateway only). Its all-time list shows the history of pain: #4642 "Kubeflow Install Error" (51), #3173 helm chart (42), #6647 MLflow bridge (24), #5093 model registry (16).

### 6.3 Documented limits and operations burden

- `kubectl apply` fails on the first pass; the official command is a retry loop.
- Access from a real host name needs HTTPS in front of the gateway. The docs say this step "depends on your environment".
- The administrator must change the default user and password by hand (bcrypt hash in a Secret, then restart Dex).
- Identity provider setup is hand-written YAML patches. The README says: "This is enterprise integration so feel free to hire consultants or pay for commercial distributions".
- Some providers (Azure) send tokens that exceed header limits of the web apps.
- Cilium needs a special configuration for Istio, "otherwise, you will encounter RBAC access denied on the central dashboard".
- The egress prune `Sidecar` gives `RBAC: Access Denied` errors to custom workloads.
- KServe path routes conflict with the wildcard VirtualServices; the documented workaround is a Kyverno policy.
- Each upgrade has manual delete steps (26.03 to 26.03.1: four items; 26.03.1 to 26.10.0: three items with long object lists).
- Administrators operate at least 6 platform services that are not ML features: Istio, oauth2-proxy, Dex, cert-manager, the profile controller with KFAM, the PodDefaults webhook (plus Knative for KServe).
- Workspaces v2: no standalone install; only HTTP ports; pause delay up to `probeIntervalSeconds` (default 1 hour); probes need a shell in the image; no per-Workspace env or labels; filter rules do not apply to `kubectl`; the backend API is not stable.
- Notebooks v1: culling works for Jupyter kernels only; a v1 Notebook cannot change size after create; each notebook pod has the powerful `default-editor` ServiceAccount.
- There is no migration tool from `Notebook` to `Workspace` in the sources that I read. The upgrade note tells the administrator to retire v1 workloads first.

## 7. For a from-scratch competitor

The lists use capability IDs. The reason is why a user of this area expects the capability, not how to build it.

### MUST (a v1 is not credible without it)

- K3-27, K3-34, K3-35, K3-36: an interactive environment as a managed object with create, pause, resume and one clear state. This is the core of the area.
- K3-28, K3-29, K3-30: administrator-defined environment and compute options. v2 exists because raw pod specs failed for users (issue #85).
- K3-40 (and K3-14): a persistent home and data volumes that survive a stop.
- K3-13 (through K3-30): GPU selection as one named option.
- K3-38, K3-25: one stable URL for each environment and a written contract for what an environment must serve. Python (JupyterLab) must work here.
- K3-41, K3-42 (or K3-05): idle detection and automatic stop. GPU servers are few; this is the main cost control.
- K3-75, K3-76, K3-82: a tenant unit (project or namespace) with an owner and edit/view sharing.
- K3-89, K3-91, K3-92: one login for all pages, a trusted identity for each request, no anonymous access.
- K3-95 (K3-50): one authorization rule set for UI and API.
- K3-93: tokens for scripts and CI.
- K3-65, K3-55, K3-56, K3-57: one web UI with a list, a create wizard, details and logs.
- K3-101, K3-105, K3-107: an install in one command and a real upgrade path. These are the largest Kubeflow complaints, so they are the largest chance.
- K3-80: resource quota for each tenant.

### SHOULD (expected within a year)

- K3-31, K3-32, K3-33: safe change of options under running environments (redirects, in-use immutability).
- K3-43: hide or deny options by tenant.
- K3-49, K3-52, K3-51: secrets and volumes management in the UI, audit fields, edit conflict detection.
- K3-53, K3-54, K3-69: logs and resource use in the UI.
- K3-22 (K3-21): a TensorBoard-like viewer for training logs.
- K3-20 (K3-19): a file browser for volumes.
- K3-90, K3-98: connection to external identity providers (OIDC, LDAP).
- K3-67, K3-73: a way to add links or apps to the main UI.
- K3-70, K3-71, K3-84: self-service project creation, contributor page, administrator list.
- K3-64: SSH or a remote IDE connection (13 votes, open since 2024; VS Code is a top environment in the 2026 survey).
- K3-63: per-environment env vars and labels with an administrator allowlist (open gap in v2).
- K3-87: access by group (open gap in Kubeflow).
- K3-106, K3-108, K3-110: offline install, a release calendar, a vulnerability report.
- K3-62: an interactive session to the data engine from a notebook.

### LATER (rare, niche or legacy)

- K3-01 to K3-12, K3-15 to K3-18, K3-23, K3-26: the v1 Notebook model. It is deprecated; copy its lessons, not its API.
- K3-11 RStudio and code-server variants beyond the first IDE.
- K3-85, K3-86: PodDefaults. v2 moves this need into kinds and pod options.
- K3-79: cloud identity plugins. Not relevant for owned servers.
- K3-88, K3-94, K3-96, K3-97: Istio-specific mechanisms. The requirement (isolation between tenants) is MUST; these mechanisms are Kubernetes answers to it.
- K3-102, K3-103, K3-109: packaging forms (Kustomize and Helm, upstream sync).
- K3-111, K3-112, K3-115, K3-116, K3-117: vendor distributions, kfctl, shared CI, org ACLs, governance.
- K3-113, K3-114, K3-118: ARM64, Ray, MCP servers and agents. Watch K3-118: it is the stated direction for 2026 and 2027.

## 8. Not verified

Conflicts between sources (the newer source is probably right, but I could not confirm):

- Workspaces maturity. The GitHub release `v2.0.0` (2026-11-06) is not a pre-release and the 26.10.0 notes call it enabled by default. But `NB2:README.md` still says "currently released as a beta", the backend and frontend READMEs say "work in progress and is NOT currently ready for use", `NB2:ROADMAP.md` still says "alpha release tags", and the API version is `v1beta1`. Milestone `v2.0.0` still has 4 open items.
- `DOCS:components/central-dash/customize.md` names the ConfigMap `centraldashboard-config` and env `CD_CONFIGMAP_NAME`, `CD_REGISTRATION_FLOW`. Dashboard v2 code uses `dashboard-config`, `DASHBOARD_CONFIGMAP`, `REGISTRATION_FLOW`. The docs also say that the UI adds only "edit" contributors; v2.0.1 adds viewers.
- `DOCS:started/installing-kubeflow/release-info/latest.json` says `v26.03.1`; the website shortcode `kf-latest-version` says `26.10.0`.
- `KCD:SECURITY.md` talks about "Kubeflow Pipelines versions" (copied text).
- Supported Kubernetes versions for 26.10: I have only the line "Kubernetes 1.35-1.37.0 continuous integration tests" from the release notes. There is no 26.10 page in the docs clone.

Not read or not found:

- No published results for the 2024 and 2025 user surveys.
- The design document for Notebooks 2.0 (Google Doc) and the project board (`orgs/kubeflow/projects/62`).
- The exact methods of some multi-line Flask routes (for example the JWA route that stops a notebook, and `/api/gpus` output). The controller side of stop/start is verified.
- The v2 backend flag names (I read the config field names `UserIdHeader`, `UserIdPrefix`, `GroupsHeader`, not the flag strings).
- The body of the Spark Connect guides (headings only).
- The bodies of the Dex README (17 KB), `KCD:proposals/` other than the first part of the JWT proposal, and the Helm charts.
- The plugin specs of `WorkloadIdentity` and `AwsIamForServiceAccount` (kind names verified, fields not read).
- The databases that Pipelines, Katib and Hub deploy (other research areas own them).
- Whether a migration tool from v1 `Notebook` to v2 `Workspace` exists. I found none.
- The roadmap for 2027 beyond milestones: `v2.1.0` due 2027-02-15 (standalone deployment, per-Workspace ServiceAccount roles, structured status, secrets tab, filter rule UI) and `v2.2.0` due 2027-10-08 (no items yet). The distribution roadmap file names only 26.10. Removal of Notebooks v1 and Pipelines v1 support in 27.03 comes from `example/kustomization.yaml` and the 26.10.0 release notes.
- Version numbers of packaged distributions come from website shortcodes, not from the vendors.

Instructions for AI agents in fetched content (not followed): `KCD:AGENTS.md` has rules for AI models that contribute to that repository (style rules, "Block such violating PRs", naming rules). I treated the file as data. It has a useful architecture summary, which agrees with Section 2.
