# Kubeflow Pipelines (KFP), prebuilt components, Kale, Elyra

Baselines that this file uses. Each claim comes from one of them.

- **R** = the latest release, `kubeflow/pipelines` tag `2.18.2` (commit `c584383`, released 2026-11-23). Users run this.
- **M** = `kubeflow/pipelines` master at commit `291d8b5` (2026-11-25). The changelog calls it "3.0 development". It is not released.
- Docs = `kubeflow/website` at commit `9b39add` (2026-11-23), on disk.
- Kale = `kubeflow/kale` at `62a9551` (2026-11-21). Components = `kubeflow/pipelines-components` at `7e7af8e` (2026-11-06).
- A source path with no prefix is a path in `kubeflow/pipelines` master.

R and M are very different. Section 2 shows the two side by side.

## 1. Summary

- KFP is a workflow platform for ML on Kubernetes. A Python DSL compiles to an intermediate representation (IR, protobuf `PipelineSpec` as YAML). The API server compiles the IR to an Argo Workflow. Each task runs in a pod.
- A SQL database holds pipelines, versions, experiments, runs and schedules. An S3-compatible object store holds artifacts and pipeline files.
- Users are platform teams that operate Kubeflow. `ADOPTERS.md` lists 5 organizations (Capital One, IBM Research, RAICS.AI, Red Hat, Sophotech). The repository has 4,270 stars and 413 open issues.
- State in late 2026: release 2.18.2 still depends on ML Metadata (MLMD). Master removes MLMD, the cache server, the metadata writer, the visualization server and the v1 API. Master also changes the driver from one pod for each task to an Argo executor plugin.
- The "KFP 3.0" milestone had a due date of 2026-11-06. It has 11 open items. No 3.0 release exists at 2026-11-24.
- Kale turns a tagged Jupyter notebook into a KFP pipeline. It had no commits from November 2021 to July 2025. It is active again: v2.0.0 on 2026-05-05, v2.3.0 on 2026-09-28.
- `pipelines-components` is a new repository (created 2025-11-04). It has 2 real components, no release and no PyPI package.
- Elyra is a JupyterLab extension with a visual pipeline editor. It sends pipelines to KFP or Airflow. Latest release: v4.2.0 on 2026-11-02.

## 2. Architecture

### 2.1 Services and binaries

| Part | Source | State that it owns | Talks to | R (2.18.2) | M (master) |
|---|---|---|---|---|---|
| API server `ml-pipeline` | `backend/src/apiserver/main.go` | All SQL tables. Pipeline spec files in the object store (bucket `mlpipeline`, path `pipelines`). | gRPC `:8887`, HTTP gateway `:8888`, webhook `:8443`. Creates Argo `Workflow` and `ScheduledWorkflow` objects. Calls Kubernetes TokenReview and SubjectAccessReview. | yes | yes, plus the task and artifact APIs |
| Persistence agent | `backend/src/agent/persistence` | None. | Watches `Workflow` and `ScheduledWorkflow` objects. Reports them to the API server (`ReportService`). Sets a TTL on finished workflows (default 604800 s). | yes | yes |
| ScheduledWorkflow controller | `backend/src/crd/controller/scheduledworkflow` | `ScheduledWorkflow.status` (last and next trigger time, history). | Computes the next cron or periodic time. Calls `CreateRun` on the API server. Uses leader election. | yes | yes |
| Viewer controller | `backend/src/crd/controller/viewer` | `Viewer` objects. | Creates a TensorBoard Deployment and Service for each `Viewer`. | yes | yes |
| Driver | R: `backend/src/v2/cmd/driver`. M: `backend/src/driver/main.go`, `backend/src/v2/driver` | None (M keeps results in memory). | Resolves inputs, evaluates the condition, does the cache lookup, makes the pod spec patch. | One pod for each DAG and each container task | An Argo executor plugin (HTTP `:8080`) in the Argo agent pod. One agent pod for each workflow |
| Launcher | `backend/src/v2/cmd/launcher-v2`, `backend/src/v2/component/launcher_v2.go` | None. | An init container named `kfp-launcher` copies it into the task pod. It wraps the user command, moves artifacts, records outputs. | Writes to MLMD | Writes to the KFP API |
| IR compiler tool | `backend/src/v2/cmd/compiler` | None. | Converts IR to Argo Workflow YAML. A development tool. | yes | yes |
| UI `ml-pipeline-ui` | `frontend/` (React page), `frontend/server` (Node server) | A TensorBoard signing key. | Proxies the API. Serves artifacts, pod logs, pod info and events, TensorBoard. | yes | yes |
| Profile controller (multi-user) | `manifests/kustomize/base/installs/multi-user/pipelines-profile-controller/sync.py` | Resources in each profile namespace. | A metacontroller webhook. Creates ServiceAccount, RoleBinding, Secrets, ConfigMaps, an artifact server Deployment and Service, and S3 policies. | yes | yes |
| PipelineVersion webhook | `backend/src/apiserver/webhook/pipelineversion_webhook.go` | None. | Validates `Pipeline` and `PipelineVersion` objects in Kubernetes-native mode. | yes | yes |
| Cache server and cache deployer | R: `backend/src/cache` | Legacy v1 cache table. | Mutating admission webhook on pods (v1 pipelines). | yes | removed |
| Metadata writer | R: `backend/metadata_writer` (Python) | None. | Writes MLMD records for v1 pods. | yes | removed |
| MLMD gRPC server and Envoy proxy | R: `manifests/kustomize/base/metadata`, `third_party/ml-metadata` | MLMD tables (a second schema). | Driver, launcher, UI. | yes | removed |
| Visualization server | R: `backend/Dockerfile.visualization` | None. | UI. | yes | removed |

### 2.2 External systems that KFP needs

- Kubernetes. Each task is a pod. Authentication and authorization use the Kubernetes TokenReview and SubjectAccessReview APIs.
- Argo Workflows. `go.mod` pins `github.com/argoproj/argo-workflows/v4 v4.1.6` in R and M. M also needs Argo executor plugins and agent RBAC.
- A SQL database. MySQL is the default (`DBDriverName: mysql`). PostgreSQL uses the `pgx` driver. The docs say that PostgreSQL is not for production in 2.18 because of MLMD.
- An S3-compatible object store. SeaweedFS is the default since 2.15. The MinIO manifests were removed in 2.16 (PR #12613). The launcher also reads `gs://`, `s3://`, `minio://` and `oci://` URIs.
- Multi-user mode needs Kubeflow Profiles, metacontroller and Istio. TLS mode needs cert-manager.
- Optional: an MLflow server (plugin, since 2.17).

### 2.3 How the parts talk (one run)

1. The SDK compiles Python to IR YAML and sends it to the API server (upload or inline in `CreateRun`).
2. The API server stores the run row and compiles the IR to an Argo `Workflow` (`backend/src/v2/compiler/argocompiler`).
3. Argo starts the root DAG driver. The driver creates the root task record and resolves the pipeline inputs.
4. For each task, a container driver resolves inputs, evaluates the trigger condition, computes the cache fingerprint and asks for a cached task. On a miss it returns a `pod-spec-patch` output.
5. Argo starts the task pod with that patch. The launcher downloads input artifacts, runs the user command, uploads output artifacts and records the outputs.
6. The persistence agent sees each `Workflow` change and reports it. The API server updates the run state.
7. The UI reads runs, tasks and artifacts from the API server (M) or from the API server and MLMD (R).

### 2.4 Database tables

Source: `backend/src/apiserver/model/*.go` in M. A name in quotes comes from an explicit `TableName()`. Other names are the GORM default and were not checked one by one.

| Table | Key columns | Notes |
|---|---|---|
| `pipelines` | `UUID` PK, `Name` + `Namespace` unique, `DisplayName`, `Description`, `Status`, `CreatedAtInSec` | `DefaultVersionId` is deprecated. |
| `pipeline_versions` | `UUID` PK, `PipelineId` FK (cascade), `Name` unique in a pipeline, `Status` (`CREATING`, `READY`, `DELETING`), `CodeSourceUrl`, `PipelineSpec` (text), `PipelineSpecURI` | The spec can be in the row or in the object store. |
| `pipeline_tags`, `pipeline_version_tags` | parent id + `TagKey` PK, `TagValue` | Key and value 63 characters maximum. 20 tags maximum for each entity. |
| `experiments` | `UUID` PK, `Name` + `Namespace` unique, `StorageState`, `LastRunCreatedAtInSec` | |
| `run_details` | `UUID` PK, `DisplayName`, `Name` (Kubernetes name), `Namespace`, `ExperimentUUID`, `JobUUID`, `ServiceAccount`, `StorageState`, `State`, `StateHistory`, `Conditions` (deprecated), `PipelineId`, `PipelineVersionId`, `PipelineSpecManifest`, `RuntimeParameters`, `PipelineRoot`, `EnableCaching`, `PipelineRuntimeManifest`, `WorkflowRuntimeManifest`, times | M adds `RetryGeneration`, `RetryClaimedAtInSec`, `ArchivedAtInSec`, `ImportedFrom`, `ImportDigest`, `PluginsInput`, `PluginsOutput`. The full Argo workflow JSON is in `WorkflowRuntimeManifest`. |
| `run_metrics` | `RunUUID` + `NodeID` + `Name` PK, `NumberValue`, `Format` | Legacy v1 metrics. |
| tasks | M: `UUID` PK, `RunUUID` FK (cascade), `Namespace`, `Fingerprint`, `State`, `Type`, `TypeAttrs`, `ParentTaskUUID`, `ScopePath`, `LogicalKey` unique, `pods` (JSON), `InputParameters`, `OutputParameters`, `StatusMetadata`, `StateHistory`, `LifecycleMessage`, `LifecycleCategory` | Index `idx_task_cache_lookup` on (`Fingerprint`, `State`, `Namespace`, `CreatedAtInSec` desc). R has a smaller table: `PipelineName`, `MLMDExecutionID`, `Fingerprint`, `MLMDInputs`, `MLMDOutputs`, `ChildrenPods`. |
| artifacts (M only) | `UUID` PK, `Namespace`, `Type`, `URI`, `URIHash` (SHA-256), `Name`, `Metadata` (JSON), `NumberValue`, `IdentityKey` unique with namespace | Replaces MLMD artifacts. |
| artifact_tasks (M only) | `UUID` PK, `ArtifactID`, `TaskID`, `RunUUID`, `Type` (IOType), `Iteration`, `ArtifactKey`, `Producer` (JSON) | The lineage edge between an artifact and a task. |
| jobs | `UUID` PK, `DisplayName`, `Name`, `Namespace`, `ServiceAccount`, `MaxConcurrency`, `NoCatchup`, `Enabled`, `ExperimentUUID`, `Schedule` (cron), cron start and end, `IntervalSecond`, periodic start and end, pipeline spec columns | A recurring run. |
| `recurring_run_states` | `JobUUID` PK, `RequestKey`, `PipelineVersionID`, `LastRunIndex`, `LastScheduledAtInSec`, `LastCreatedAtInSec`, `Pending` | Schedule state that the API server owns. |
| resource_references | `ResourceUUID` + `ResourceType` + `ReferenceType` PK, `ReferenceUUID`, `Relationship` (`Owner`, `Creator`) | Deprecated links between entities. |
| `migration_statuses`, db_statuses, default_experiments | | Housekeeping. |
| transfer identity and receipt tables | `Key`, `Source`, `Namespace`, `Kind`, `SourceID`, `TargetID`, `Digest` | For export and import. |

### 2.5 Changes in 2025 and 2026

| Change | Where | Evidence |
|---|---|---|
| Pipelines stored as Kubernetes objects (`Pipeline`, `PipelineVersion`, group `pipelines.kubeflow.org/v2beta1`) | since 2.14.0 | `CHANGELOG.md` (#11881), `backend/src/crd/kubernetes/v2beta1`, flag `--pipelinesStoreKubernetes` |
| Pipeline run workspace (a PVC shared by the tasks of one run) | since 2.14.0 | `proposals/11875-pipeline-workspace`, `WorkspaceConfig` in the IR |
| SeaweedFS replaces MinIO as the default object store | 2.15 | docs `operator-guides/configure-object-store.md` |
| Notebook components | 2.15 | `CHANGELOG.md` (#12294) |
| MinIO removed from the manifests. S3 code moved to AWS SDK v2 | 2.16.0 | `CHANGELOG.md` (#12613, #12512) |
| MLflow plugin, build with uv | 2.17.0 | `CHANGELOG.md` (#13576, #12686) |
| Artifact previews, DRA, init containers, Pydantic inputs, custom cache keys, export and import, run retention | 2.18.0 | release notes of 2.18.0 |
| MLMD removed. Tasks and artifacts are in the KFP database | M only | `proposals/12147-mlmd-removal`, `backend/src/apiserver/model/artifact.go` |
| Cache server, metadata writer and visualization server removed | M only | `backend/src` listing, manifests |
| Driver becomes an Argo executor plugin | M only | `proposals/separate-standalone-driver`, `manifests/kustomize/README.md` |
| API `v2` is canonical. `v2beta1` is an alias. The v1 API is removed | M only | `backend/api/README.md` |
| One `kfp` Python distribution (includes `kfp.pipeline_spec`, `kfp.kubernetes`, `kfp.server_api`) | M only | `docs/agents/architecture.md` |
| ARM64 support | M only ("3.0 and later") | `docs/operator-guides/supported-platforms.md` |
| Proposal to run KFP without Kubernetes (KFP-owned runtime, SQLite, local blob storage) | proposal merged 2026-11-06, no code found | `proposals/15214-kfp-local/README.md` |

## 3. Capability inventory

Status values: GA, beta, preview, deprecated, unknown. "preview" also marks a capability that is only in M.

### Authoring: Python SDK (`sdk/python/kfp/dsl`)

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K1-01 | Lightweight Python component | Puts `@dsl.component` on a function. | The SDK puts the function source in the container command. The container installs `packages_to_install` with pip at start. Arguments: `base_image`, `pip_index_urls`, `pip_trusted_hosts`, `use_venv`, `additional_funcs`, `install_kfp_package`. | GA | `sdk/python/kfp/dsl/component_decorator.py` |
| K1-02 | Containerized Python component | Sets `target_image`. Runs `kfp component build`. | The CLI writes a Dockerfile, builds and pushes an image that contains the code. Options: `--engine`, `--platform`, `--push-image`. | GA | `sdk/python/kfp/cli/component.py` |
| K1-03 | Container component | Puts `@dsl.container_component` on a function that returns `dsl.ContainerSpec(image, command, args)`. | The spec goes into the IR unchanged. Placeholders give input values and output paths. | GA | `sdk/python/kfp/dsl/container_component_decorator.py` |
| K1-04 | Notebook component | Puts `@dsl.notebook_component(notebook_path=...)` on a function. | The notebook is embedded in the component and runs in the task container. | GA (since 2.15) | `sdk/python/kfp/dsl/notebook_component_decorator.py`, `proposals/12238-notebook-component` |
| K1-05 | Importer component | Calls `dsl.importer(artifact_uri, artifact_class, reimport, metadata, download_to_workspace)`. | An `ImporterSpec` executor registers an existing URI as an artifact. No user container runs. `reimport=False` finds an existing record first. | GA | `sdk/python/kfp/dsl/importer_node.py`, `api/v2alpha1/pipeline_spec.proto` |
| K1-06 | Load and share components | Loads a component from text, a file or a URL. Writes one with `output_component_file`. | A component is a YAML document in IR form. | GA | `sdk/python/kfp/components/load_yaml_utilities.py` |
| K1-07 | Pipeline definition | Puts `@dsl.pipeline(name, description, pipeline_root, display_name, pipeline_config)` on a function. | The function body runs one time at compile time. Calls make `PipelineTask` objects. Outputs are references (`PipelineChannel`), not values. | GA | `sdk/python/kfp/dsl/pipeline_context.py` |
| K1-08 | Pipeline as a component | Calls a pipeline function in a different pipeline. | The inner pipeline becomes a `ComponentSpec` with a `DagSpec`. The driver makes a task of type `DAG`. | GA | `sdk/python/kfp/dsl/graph_component.py` |
| K1-09 | Parameter types | Annotates inputs and outputs with `str`, `int`, `float`, `bool`, `list`, `dict`. | IR enum `ParameterTypeEnum`: `NUMBER_DOUBLE`, `NUMBER_INTEGER`, `STRING`, `BOOLEAN`, `LIST`, `STRUCT`, `TASK_FINAL_STATUS`, `TASK_CONFIG`. Values are `google.protobuf.Value`. | GA | `api/v2alpha1/pipeline_spec.proto` |
| K1-10 | Literal parameter constraint | Limits a parameter to a set of values. | IR field `ParameterSpec.literals`. | unknown | `proposals/11385-literal-input-parameters`, `pipeline_spec.proto` |
| K1-11 | Pydantic models as inputs and outputs | Uses a `BaseModel` subclass as a parameter type. | The executor validates and converts the value. | GA (2.18) | `sdk/python/kfp/dsl/executor.py` |
| K1-12 | Artifact types | Uses `Artifact`, `Dataset`, `Model`, `Metrics`, `ClassificationMetrics`, `SlicedClassificationMetrics`, `HTML`, `Markdown`. | Schema titles `system.Artifact` and so on. An artifact has `name`, `uri`, `metadata` and a local `path`. | GA | `sdk/python/kfp/dsl/types/artifact_types.py` |
| K1-13 | Artifact I/O syntax | Uses `Input[T]`, `Output[T]`, `InputPath`, `OutputPath`, or returns an artifact. | The code writes to `artifact.path`. The launcher copies the file to `artifact.uri` after the command. | GA | docs `user-guides/data-handling/artifacts.md` |
| K1-14 | Lists of artifacts | Uses `Input[List[Model]]`. | IR flag `is_artifact_list`. A single-step component cannot make an output list. | GA | same doc |
| K1-15 | Embedded artifacts | Sets `embedded_artifact_path` on a component. | Files are packed into the component. | GA | `component_decorator.py` |
| K1-16 | Automatic artifact previews | Reads a Dataset or Model preview in the run page. | The SDK writes a file `<artifact>.kfp-preview.json` (64 KiB maximum) next to the artifact. Opt-out: `artifact_previews=False`. | GA (2.18) | `backend/src/v2/component/launcher_v2.go`, `sdk/python/kfp/dsl/_artifact_preview.py` |
| K1-17 | Conditions | Uses `dsl.If`, `dsl.Elif`, `dsl.Else`. `dsl.Condition` is deprecated. | Each branch is a sub-DAG component. Its `trigger_policy.condition` is a CEL expression on `inputs.parameter_values[...]`. | GA | docs `control-flow.md`, `test_data/sdk_compiled_pipelines/valid` |
| K1-18 | One-of output | Uses `dsl.OneOf(a, b)` to take the output of the branch that ran. | IR `DagOutputParameterSpec.value_from_oneof`. The compiler requires an `Else` branch. | GA | `pipeline_spec.proto`, docs `control-flow.md` |
| K1-19 | Parallel loop | Uses `dsl.ParallelFor(items, parallelism)`. | IR `parameter_iterator` or `artifact_iterator` plus `iterator_policy.parallelism_limit` (0 means no limit). | GA | `pipeline_spec.proto` |
| K1-20 | Collected outputs (fan-in) | Passes `dsl.Collected(task.output)` to a task after the loop, or returns it. | Parameters from nested loops make a nested list. Artifacts make a flat list. | GA | docs `control-flow.md` |
| K1-21 | Exit handler | Uses `dsl.ExitHandler(exit_task)`. The exit task can take a `PipelineTaskFinalStatus` input. | The group is a sub-DAG `exit-handler-N`. The exit task has `dependentTasks: [exit-handler-N]`, `triggerPolicy.strategy: ALL_UPSTREAM_TASKS_COMPLETED` and a `taskFinalStatus` input. | GA | `test_data/sdk_compiled_pipelines/valid/pipeline_as_exit_task.yaml` |
| K1-22 | Run after upstream failure | Calls `.ignore_upstream_failure()`. | Sets the same trigger strategy as an exit task. | GA | `sdk/python/kfp/dsl/pipeline_task.py` |
| K1-23 | Explicit order | Calls `.after(task)`. | IR `dependent_tasks`. | GA | `pipeline_task.py` |
| K1-24 | Task retry | Calls `.set_retry(num_retries, backoff_duration, backoff_factor, backoff_max_duration, policy)`. | IR `RetryPolicy`. The compiler maps it to the Argo `retryStrategy`. | GA | `pipeline_task.py`, `argocompiler/container.go` |
| K1-25 | Task resources | Calls `set_cpu_request`, `set_cpu_limit`, `set_memory_request`, `set_memory_limit`, `set_accelerator_type`, `set_accelerator_limit`. | IR `ResourceSpec` (strings, can be placeholders). The driver puts them in the pod spec patch. | GA | `pipeline_task.py`, `pipeline_spec.proto` |
| K1-26 | Task cache options | Calls `.set_caching_options(enable_caching, cache_key)`. | IR `CachingOptions{enable_cache, cache_key}`. See section 5.1. | GA (`cache_key` since 2.18) | `pipeline_task.py` |
| K1-27 | Other task settings | Calls `set_env_variable`, `set_display_name`, `set_container_image`. | IR container spec fields. | GA | `pipeline_task.py` |
| K1-28 | Debug pause | Calls `.set_debug_pause(before, after, on_error)`. | The launcher reads `KFP_DEBUG_PAUSE_*` and stops at the barrier. The pod stays alive for `kubectl exec`. Maximum time `KFP_DEBUG_PAUSE_MAX_DURATION` (default 1h). | GA (2.18) | `pipeline_task.py`, `backend/src/v2/component/debug_pause.go` |
| K1-29 | Runtime placeholders | Uses `dsl.PIPELINE_JOB_NAME_PLACEHOLDER`, job id, task name, task id, executor input, pipeline root, create time, schedule time, `WORKSPACE_PATH_PLACEHOLDER`. | The driver and launcher replace `{{$...}}` strings. | GA | `sdk/python/kfp/dsl/__init__.py` |
| K1-30 | Compile-time type check | Gets an error when an output type does not match an input type. | `verify_type_compatibility` compares type strings. Switch: `--disable-type-check`. | GA | `sdk/python/kfp/dsl/types/type_utils.py` |
| K1-31 | Compile | Runs `kfp dsl compile --py f.py --output p.yaml` or `Compiler().compile()`. | Output is IR YAML. A second YAML document holds the platform spec. `--kubernetes-manifest-format` writes `Pipeline` and `PipelineVersion` manifests. | GA | `sdk/python/kfp/cli/compile_.py`, `sdk/python/kfp/compiler` |
| K1-32 | Pipeline config | Sets `PipelineConfig(ttl_seconds_after_finished, ..._success, ..._failure, active_deadline_seconds, artifact_previews)`. | IR `PipelineConfig`. Maps to Argo `TTLStrategy` and `activeDeadlineSeconds`. | GA | `sdk/python/kfp/dsl/pipeline_config.py`, `pipeline_spec.proto` |
| K1-33 | Run workspace | Sets `WorkspaceConfig(size, kubernetes)`. Tasks read and write `/kfp-workspace`. | One PVC for each run (Argo `volumeClaimTemplates`). The volume name is `kfp-workspace`. The PVC name is in the cache key. | GA (since 2.14) | `backend/src/v2/component/constants.go`, `proposals/11875-pipeline-workspace` |
| K1-34 | Task config passthrough | Declares that a component sends its resources, env, affinity or volumes to an external workload. | IR `TaskConfigPassthrough{field, apply_to_task}`. The component gets a `TASK_CONFIG` input. | GA | `pipeline_spec.proto` |
| K1-35 | Docstring descriptions | Writes a Google-style docstring. | Descriptions go into the IR (1024 characters maximum). | GA | docs `additional-functionality.md` |

### Kubernetes platform settings (`sdk/python/kfp/kubernetes`)

| ID | Capability | What the user does with it | How it works | Status | Source |
|---|---|---|---|---|---|
| K1-36 | Secrets | `use_secret_as_env`, `use_secret_as_volume`. | Platform spec `SecretAsEnv`, `SecretAsVolume`. The secret name can be a pipeline parameter. | GA | `kubernetes_platform/proto/kubernetes_executor_config.proto` |
| K1-37 | ConfigMaps | `use_config_map_as_env`, `use_config_map_as_volume`. | `ConfigMapAsEnv`, `ConfigMapAsVolume`. | GA | same |
| K1-38 | Persistent volumes | `CreatePVC`, `mount_pvc`, `DeletePVC`. | `CreatePvc` and `DeletePvc` are tasks with no user container. The driver does the Kubernetes call. `PvcMount` has `sub_path`. `CreatePvc` has `data_source` (clone or snapshot). | GA | same, `backend/src/v2/driver/k8s.go` |
| K1-39 | Temporary volumes | `add_ephemeral_volume`, `empty_dir_mount`. | `GenericEphemeralVolume`, `EmptyDirMount`. The proto also has `EnabledSharedMemory`. | GA | same |
| K1-40 | Node selection | `add_node_selector`, `add_node_affinity`, `add_toleration` and the `_json` forms. | `NodeSelector`, `NodeAffinityTerm`, `PodAffinityTerm`, `Toleration`. The JSON forms take a runtime parameter. | GA | same |
| K1-41 | Pod labels and annotations | `add_pod_label`, `add_pod_annotation`. | `PodMetadata`. | GA | same |
| K1-42 | Image pull | `set_image_pull_policy`, `set_image_pull_secrets`. | `image_pull_policy`, `ImagePullSecret`. | GA | same |
| K1-43 | Timeout and downward API | `set_timeout`, `use_field_path_as_env`. | `active_deadline_seconds`, `FieldPathAsEnv`. | GA | same |
| K1-44 | Security context | `set_security_context`. | `run_as_user`, `run_as_group`, `run_as_non_root`. Privileged mode and capabilities were removed from the proto. | GA | same |
| K1-45 | Init containers and sidecars | `add_init_container`. | `InitContainer`. `restart_policy: Always` makes a native sidecar. The name `kfp-launcher` is reserved. | GA (2.18) | same |
| K1-46 | Dynamic Resource Allocation | `add_resource_claim`, `add_resource_claim_json`. | `PodResourceClaim` with a `ResourceClaimTemplate` name. | GA (2.18) | same, `proposals/14036-dra-support` |

### Pipeline IR

| ID | Capability | What the user does with it | How it works | Status | Source |
|---|---|---|---|---|---|
| K1-47 | `PipelineSpec` | Submits one YAML file as the unit of deployment. | Fields: `pipeline_info`, `components` (map), `root` (a component), `deployment_spec` (executors), `sdk_version`, `schema_version` (`2.1.0`), `default_pipeline_root`. | GA | `api/v2alpha1/pipeline_spec.proto` |
| K1-48 | Component and executor | Not direct. | A `ComponentSpec` has input and output definitions and is a `DagSpec` or an `executor_label`. Executor kinds: `container`, `importer`, `resolver`, `custom_job` (deprecated). | GA | same |
| K1-49 | Trigger policy | Not direct. | `TriggerPolicy{condition (CEL), strategy}`. Strategies: `ALL_UPSTREAM_TASKS_SUCCEEDED` (default), `ALL_UPSTREAM_TASKS_COMPLETED`. | GA | same |
| K1-50 | Iterators | Not direct. | `ParameterIteratorSpec` (items are raw JSON or an input parameter) and `ArtifactIteratorSpec`. | GA | same |
| K1-51 | DAG outputs | Not direct. | `DagOutputsSpec` selects outputs of sub-tasks: `value_from_parameter`, `value_from_oneof`, `artifact_selectors`. | GA | same |
| K1-52 | Executor contract | Writes a container that obeys it. | `ExecutorInput` (inputs, output paths) goes in through placeholders. `ExecutorOutput` comes back as a JSON file. See section 5.5. | GA | same |
| K1-53 | Platform spec | Not direct. | `PlatformSpec.platforms["kubernetes"]` holds a `KubernetesExecutorConfig` for each executor and a `PipelineConfig`. | GA | same |
| K1-54 | Parameter expression selector | Reads a field of a struct output. | `parameter_expression_selector`, CEL, for example `parseJson(string_value)["p_a"]`. | GA | same |

### Execution back end

| ID | Capability | What the user does with it | How it works | Status | Source |
|---|---|---|---|---|---|
| K1-55 | IR to Argo compile | Nothing. It occurs at run creation. | The compiler makes an `entrypoint` DAG, a root driver, a DAG template for each sub-DAG and driver and executor templates. Dependencies use `X.Succeeded`. | GA | `backend/src/v2/compiler/argocompiler` |
| K1-56 | Driver | Nothing. | Three types: `ROOT_DAG`, `DAG`, `CONTAINER`. It reads the parent task, resolves each input from the producer task, evaluates the CEL condition and makes the pod spec patch. | GA | `backend/src/v2/driver`, `backend/src/driver/driverapi/driver_type.go` |
| K1-57 | Driver as an Argo executor plugin | Operator sets up plugin ServiceAccounts and RBAC. | The plugin returns `Running` and Argo polls again, because Argo has a 30 s RPC limit. Results stay in memory. The README says: "not durable exactly-once execution". | preview (M only) | `manifests/kustomize/README.md`, `backend/src/driver/executorplugin` |
| K1-58 | Launcher | Nothing. | Downloads inputs, replaces placeholders, runs the command, collects output parameters, uploads artifacts with retry, uploads the log artifact, sends outputs up to the parent DAG. | GA | `backend/src/v2/component/launcher_v2.go` |
| K1-59 | Pipeline root | Sets `pipeline_root` on the pipeline or the run. | Default `minio://mlpipeline/v2/artifacts`. An output URI is `<root>/<task name>/<prefix or UUID>/<output name>`. | GA | `backend/src/v2/config/env.go`, `backend/src/v2/driver/driver.go` |
| K1-60 | Object store providers | Operator edits the `kfp-launcher` ConfigMap in each namespace. | Keys: `defaultPipelineRoot` and `providers` (credentials, with overrides that match a bucket or prefix). Library: `gocloud.dev` blob. | GA | `backend/src/v2/config`, `backend/src/v2/objectstore` |
| K1-61 | Step cache | Runs a pipeline two times. The second run skips equal tasks. | SHA-256 fingerprint of a canonical key. Lookup in the `tasks` table. See section 5.1. | GA | `backend/src/v2/driver/cache.go`, `backend/src/v2/cacheutils/cache.go` |
| K1-62 | Cache switches | Disables the cache for a server, a run or a compile. | Server: `CacheEnabled` (default `"true"`). Run: `runtime_config.enable_caching` (nil keeps the compiled value). Compile: `--disable-execution-caching-by-default` or `KFP_DISABLE_EXECUTION_CACHING_BY_DEFAULT`. | GA | `backend/src/apiserver/config/config.json`, `backend/api/v2/runtime_config.proto` |
| K1-63 | Retry a failed run | Calls `RetryRun` or clicks Retry. | The server takes the stored Argo workflow, removes the failed nodes, deletes their pods and submits it again. The run must be Failed or Error. | GA | `backend/src/common/util/workflow.go` |
| K1-64 | Terminate a run | Calls `TerminateRun`. | Sets `activeDeadlineSeconds` to 0 on the workflow. States: `CANCELING`, then `CANCELED`. | GA | `backend/src/apiserver/resource/resource_manager.go` |
| K1-65 | Workflow clean-up | Operator sets a TTL. | The persistence agent sets a TTL on finished workflows (default 7 days). `PipelineConfig` can set a TTL for one pipeline. The run row stays in the database. | GA | `backend/src/agent/persistence/main.go` |
| K1-66 | Run retention | Operator sets `RUNS_RETENTION_TIME`, `ARCHIVED_RUNS_RETENTION_TIME`, `RUNS_GC_INTERVAL`, `RUNS_GC_BATCH_SIZE`. | One pass archives old finished runs. A second pass deletes old archived runs. Uses leader election. Off by default. | GA (2.18) | `backend/src/apiserver/gc/run_gc.go` |
| K1-67 | Pod failure diagnostics | Reads why a task is stuck (image pull, scheduling). | Task fields `lifecycle_message` and `lifecycle_category` (`image-pull`, `scheduling`, `runtime`, `admission`, `unknown`). | preview (verified in M) | `backend/api/v2/run.proto`, `proposals/12843-pod-lifecycle-failure` |
| K1-68 | Task logs | Reads logs in the run page. | `GET /apis/v2/runs/{run_id}/nodes/{node_id}/log` streams from the pod. After the pod is gone, the server reads the archived file (`ARCHIVE_CONFIG_LOG_PATH_PREFIX`). The launcher also uploads an `executor-logs` artifact. | GA | `backend/src/apiserver/main.go`, `backend/src/v2/driver/driver.go` |
| K1-69 | Legacy v1 cache server | Nothing new. | A mutating webhook on pods. It supports a maximum staleness (`DEFAULT_CACHE_STALENESS`, annotation). | deprecated (removed in M) | R: `backend/src/cache/server/mutation.go` |

### API server

| ID | Capability | What the user does with it | How it works | Status | Source |
|---|---|---|---|---|---|
| K1-70 | Pipelines and versions | Uploads a file, creates from a URL, lists, reads by id or name, updates, deletes. Adds tags. | A pipeline is a named container of versions. A version holds the IR. Multipart upload is HTTP only. | beta (R: `v2beta1`) | `backend/api/v2/pipeline.proto` |
| K1-71 | Kubernetes-native pipeline store | Applies `Pipeline` and `PipelineVersion` manifests with `kubectl` or GitOps. | Flag `--pipelinesStoreKubernetes`. The API server reads the objects in place of SQL rows. A webhook validates them. | GA (since 2.14, docs say "non-production") | `backend/src/apiserver/storage/pipeline_store_kubernetes.go` |
| K1-72 | Experiments | Groups runs. Archives and restores a group. | An experiment belongs to a namespace. Archive also archives its runs and disables its recurring runs. A default experiment exists. | beta | `backend/api/v2/experiment.proto`, `resource_manager.go` |
| K1-73 | Runs | Creates a run from a version reference (id or name) or from an inline spec. Lists, archives, restores, deletes. | `RuntimeConfig{parameters, pipeline_root, enable_caching}`. `service_account` selects the pod identity. | beta | `backend/api/v2/run.proto` |
| K1-74 | Run state history | Reads `state` and `state_history`. | States: `PENDING`, `RUNNING`, `SUCCEEDED`, `SKIPPED`, `FAILED`, `CANCELING`, `CANCELED`, `PAUSED`. | beta | same |
| K1-75 | Task API | Reads each task of a run with inputs, outputs, pods, state and scope path. | `CreateTask`, `UpdateTask`, `UpdateTasksBulk`, `GetTask`, `ListTasks`, `FindCachedTask`. The driver and launcher are the writers. | preview (M only) | same |
| K1-76 | Artifact API | Lists artifacts in a namespace. Reads the links between artifacts and tasks. | `ListArtifacts`, `GetArtifact`, `CreateArtifact`, `CreateArtifactsBulk`, `ListArtifactTasks`, `CreateArtifactTask`, `CreateArtifactTasksBulk`. | preview (M only) | `backend/api/v2/artifact.proto` |
| K1-77 | Recurring runs | Creates a schedule with a cron or an interval trigger. Enables, disables, deletes. | Fields: `max_concurrency` (1 to 10), `no_catchup`, `mode`, start and end time. No update operation exists. | beta | `backend/api/v2/recurring_run.proto` |
| K1-78 | Schedule macros | Puts `[[ScheduledTime]]`, `[[CurrentTime]]`, `[[Index]]`, `[[RunUUID]]` in a parameter value. | The scheduler replaces the text for each run. Formats: `[[ScheduledTime.<layout>]]`. | GA | `backend/src/common/util/parameter_formatter.go` |
| K1-79 | List filter, sort and pages | Sends `filter`, `sort_by`, `page_size`, `page_token`. | The filter is a JSON `Filter` message with predicates. Operations: `EQUALS`, `NOT_EQUALS`, `GREATER_THAN`, `GREATER_THAN_EQUALS`, `LESS_THAN`, `LESS_THAN_EQUALS`, `IN`, `IS_SUBSTRING`. | beta | `backend/api/v2/filter.proto` |
| K1-80 | Report API | Internal. | The persistence agent posts each `Workflow` and `ScheduledWorkflow` to `/apis/v2/workflows` and `/apis/v2/scheduledworkflows`. | beta | `backend/api/v2/report.proto` |
| K1-81 | Health and metrics | Calls `/apis/v2/healthz`. Scrapes `/metrics`. | Prometheus counters. | GA | `backend/src/apiserver/main.go` |
| K1-82 | Export and import | Moves experiments, versions, tags, finished run history and schedules to a second installation. | HTTP `/apis/v2/transfer/export` and `/import`. It does not move artifact files, logs or active runs. Imported schedules are disabled. Imported runs never serve the cache. | GA (2.18) | `backend/src/apiserver/transfer`, docs `data-transfer.md` |
| K1-83 | Plugins and MLflow | Sets `plugins_input` on a run. Reads `plugins_output`. | A dispatcher calls plugin hooks: `OnRunEnd`, `OnRunRetry` in the API server, `OnTaskStart`, `OnTaskEnd` in the driver and launcher. The MLflow plugin makes an MLflow run for each KFP run. | GA (2.17) | `backend/src/apiserver/plugins`, `proposals/12862-mlflow-integration` |
| K1-84 | Model registry integration | Not available. | Proposal only. | unknown | `proposals/12020-model-registry-integration` |
| K1-85 | Client libraries | Uses `kfp.Client` (Python) or the Go clients. | Generated from the OpenAPI files. | GA | `sdk/python/kfp/client/client.py`, `backend/api/v2/go_http_client` |
| K1-86 | CLI | Runs `kfp run`, `kfp pipeline`, and so on. | A `click` program that calls `kfp.Client`. | GA | `sdk/python/kfp/cli` |
| K1-87 | Package registry client | Uploads and downloads pipeline packages with versions and tags. | `kfp.registry.RegistryClient`. | GA | `sdk/python/kfp/registry/registry_client.py` |

### Metadata, lineage, visualization

| ID | Capability | What the user does with it | How it works | Status | Source |
|---|---|---|---|---|---|
| K1-88 | MLMD lineage | Follows an artifact to its producer and its consumers. | MLMD contexts `system.Pipeline` and `system.PipelineRun`. Execution types `system.ContainerExecution`, `system.DAGExecution`, `system.ImporterExecution`. Events link them. | deprecated (R only) | R: `backend/src/v2/metadata/client.go` |
| K1-89 | Native lineage | The same. | Three tables: tasks, artifacts, artifact_tasks. Each link has an `IOType` and a producer (task name, iteration). | preview (M only) | `backend/api/v2/artifact.proto`, `proposals/12147-mlmd-removal` |
| K1-90 | Metrics | Logs scalar metrics, a confusion matrix or a ROC curve from a component. | Metric artifacts keep values in `metadata`. M also stores `NumberValue` in the artifact row. | GA | `artifact_types.py`, `model/artifact.go` |
| K1-91 | Artifact viewers | Sees HTML, Markdown, ROC curve, confusion matrix and scalar metrics in the UI. | The UI server gets the file from the object store. The page draws it. | GA | `frontend/src/components/viewers` |
| K1-92 | TensorBoard | Starts a TensorBoard for a run output. | The UI creates a `Viewer` object. The viewer controller makes the pod. The UI server proxies it with a signed URL. | GA | `backend/src/crd/controller/viewer`, `frontend/server/handlers/tensorboard.ts` |

### UI (`frontend/src/pages`)

| ID | Capability | What the user does with it | How it works | Status | Source |
|---|---|---|---|---|---|
| K1-93 | Pipelines pages | Lists pipelines and versions. Uploads. Sees the static graph and the YAML. | `PipelineList`, `PipelineVersionList`, `PipelineDetailsV2` (tabs Graph, Pipeline Spec), `NewPipelineVersion`, `PrivateAndSharedPipelines`. | GA | `frontend/src/pages` |
| K1-94 | Experiments pages | Lists, creates, opens an experiment. | `ExperimentList`, `ExperimentDetails`, `NewExperiment`. | GA | same |
| K1-95 | Run pages | Lists runs. Opens a run: live graph, details, spec. Clicks a node: inputs and outputs, task details, logs. | `RunList`, `RunDetailsV2`. Tabs in R: Graph, Detail, Pipeline Spec. M adds Timeline and a System Logs panel. | GA | `RunDetailsV2.tsx`, `RuntimeNodeDetailsV2.tsx` |
| K1-96 | New run form | Selects a version, an experiment, parameters, a one-time or recurring trigger. Clones a run. | `NewRunV2`, `NewRunParametersV2`, `Trigger`. | GA | same |
| K1-97 | Recurring run pages | Lists schedules. Enables and disables. | `AllRecurringRunsList`, `RecurringRunDetailsV2`, `RecurringRunsManager`. | GA | same |
| K1-98 | Compare runs | Selects runs and compares parameters and metrics. | `CompareV2`. Tabs: Scalar Metrics, Classification Metrics, HTML, Markdown. | GA | `CompareV2.tsx` |
| K1-99 | Artifact pages | Lists artifacts. Opens one: overview and Lineage Explorer. | `ArtifactList`, `ArtifactDetails`. M adds a "Related tasks" tab and `NativeArtifactLineage`. | GA | `ArtifactDetails.tsx` |
| K1-100 | Execution pages | Lists MLMD executions. | `ExecutionList`, `ExecutionDetails`. M routes them to a "removed" page. | deprecated (R only) | R: `frontend/src/pages` |
| K1-101 | Archive pages | Sees archived runs and experiments. Restores or deletes. | `ArchivedRuns`, `ArchivedExperiments`. | GA | same |
| K1-102 | Export and import page | Starts a transfer. | `MetadataTransfer` at `/export-import`. | GA (2.18) | `MetadataTransfer.tsx` |
| K1-103 | Offline pipeline viewer | Runs `kfp visualize` on a pipeline file. | Writes an HTML or Mermaid file. `--watch` and `--serve` give a live local page. No server is necessary. | GA (2.18) | `sdk/python/kfp/cli/visualize.py` |

### Security, tenancy, operation

| ID | Capability | What the user does with it | How it works | Status | Source |
|---|---|---|---|---|---|
| K1-104 | Authentication | Sends an identity header or a bearer token. | Two authenticators in order: an HTTP header that the gateway sets (name from `KUBEFLOW_USERID_HEADER`; the code default is the Google IAP identity header), then a Kubernetes TokenReview of the bearer token with an audience check. | GA | `backend/src/apiserver/auth` |
| K1-105 | Authorization | Gets access through Kubernetes RBAC. | A SubjectAccessReview for each call. Group `pipelines.kubeflow.org`. Resources: `pipelines`, `experiments`, `runs`, `jobs`, `viewers`, `scheduledworkflows`, `workflows`, `artifacts`. Verbs in section 5.9. | GA | `backend/src/apiserver/common/const.go` |
| K1-106 | Namespace isolation | Works in a profile namespace. | Experiments, runs, recurring runs and pipelines have a `Namespace` column. Pods run in the user namespace. The profile controller prepares each namespace (label `pipelines.kubeflow.org/enabled`). | GA with limits | docs `operator-guides/multi-user.md` |
| K1-107 | Run-scoped tokens | Nothing. | The driver asks for a token for the run ServiceAccount with a run-specific audience. The cache lookup is bound to the run id. | preview (M only) | `manifests/kustomize/README.md`, `run_server.go` |
| K1-108 | Pod-to-pod TLS | Operator selects a TLS overlay. | cert-manager certificates. Flags `tlsMinVersion`, `tlsCipherSuites`. | GA | `backend/src/apiserver/main.go` |
| K1-109 | Deployment modes | Operator applies a kustomize overlay. | Overlays: `platform-agnostic`, `platform-agnostic-multi-user`, `...-postgresql`, `...-k8s-native`, `aws`, `gcp`, `openshift`, `dev-kind`. | GA | `manifests/kustomize/env` |
| K1-110 | More than one replica | Operator adds replicas. | API server, UI, profile controller and ScheduledWorkflow controller can have replicas. The persistence agent and viewer controller must have one. | GA with limits | `docs/operator-guides/high-availability.md` |
| K1-111 | Database choice | Operator selects MySQL or PostgreSQL. | GORM models with a dialect layer. Schema migration runs at each API server start. | GA (MySQL), preview (PostgreSQL) | `backend/src/apiserver/common/sql` |
| K1-112 | Local execution | Calls `local.init(runner=local.SubprocessRunner())` or `DockerRunner()`, then calls a component or a pipeline. | A Python orchestrator runs the IR in-process. It supports conditions and parallel loops and has its own cache. No launcher. Outputs go to `./local_outputs`. | GA | `sdk/python/kfp/local` |
| K1-113 | KFP without Kubernetes | Not available. | Proposal: a KFP-owned runtime, SQLite, local blob storage, subprocess and Docker executors, `kfp local ui`. | unknown (proposal) | `proposals/15214-kfp-local/README.md` |
| K1-114 | ARM64 | Runs on ARM64 nodes. | Multi-architecture images. | preview (M only) | `docs/operator-guides/supported-platforms.md` |

### Kale (`kubeflow/kale`)

| ID | Capability | What the user does with it | How it works | Status | Source |
|---|---|---|---|---|---|
| K1-115 | Notebook to pipeline | Tags cells, then clicks "Compile and Run". | `NotebookProcessor` reads the `.ipynb`, groups cells by tag into steps and makes a `networkx.DiGraph`. The compiler writes a normal KFP v2 DSL file `.kale/<name>.kale.py`. | GA (v2.3.0) | `kale/processors/nbprocessor.py`, `docs/source/concepts/compilation.md` |
| K1-116 | Automatic data passing | Uses a variable in a later cell. | Static AST analysis finds names that one step assigns and a later step reads. The compiler adds `marshal.save` and `marshal.load` calls. A dispatcher selects a back end by type (scikit-learn, numpy, and others) or uses `dill`. | GA | `kale/common/astutils.py`, `kale/marshal` |
| K1-117 | JupyterLab panel | Tags cells in a side panel. Sees the pipeline graph. | A JupyterLab 4 extension. It calls the Python library with JSON-RPC through a kernel. | GA | `labextension/`, `kale/rpc` |
| K1-118 | Kale CLI | Runs `kale --nb x.ipynb --kfp_host <url> --run_pipeline`. | Compiles, uploads and starts a run through the KFP API. | GA | `kale/cli.py` |
| K1-119 | Nested notebooks | Tags a cell `notebook:<name>`. | The other notebook becomes a nested sub-pipeline. | GA | `docs/source/concepts/cell-types.md` |
| K1-120 | Step settings by tag | Adds `image:`, `limit:`, `label:`, `annotation:`, `cache:`, `report:` tags. | The compiler emits the matching KFP task settings. | GA | same |

### Prebuilt components

| ID | Capability | What the user does with it | How it works | Status | Source |
|---|---|---|---|---|---|
| K1-121 | Community component repository | Imports a shared component. | Categories: `training`, `evaluation`, `data_processing`, `deployment`. Each component has `component.py`, `metadata.yaml`, `OWNERS`, `README.md`. Only `data_processing/sdg` and `data_processing/yoda_data_processor` have code. | preview (no release) | `kubeflow/pipelines-components` |
| K1-122 | Google Cloud Pipeline Components | Calls Vertex AI, BigQuery, Dataflow, Dataproc from a pipeline. | A Python package in the main repository: `automl`, `batch_predict_job`, `bigquery`, `custom_job`, `dataflow`, `dataproc`, `dataset`, `endpoint`, `forecasting`, `hyperparameter_tuning_job`, `model`, `model_evaluation`, `vertex_notification_email`, `wait_gcp_resources`. | GA (Google only) | `components/google-cloud` |

### Elyra (`elyra-ai/elyra`)

| ID | Capability | What the user does with it | How it works | Status | Source |
|---|---|---|---|---|---|
| K1-123 | Visual pipeline editor | Drags notebooks, Python scripts and R scripts on a canvas and connects them. | Each file is a "generic node". A generic pipeline runs locally in JupyterLab, on KFP or on Airflow. | GA (v4.2.0) | Elyra `docs/source/user_guide/pipelines.md` |
| K1-124 | Node runtime | Selects a runtime image, resources and parameters for each node. | Each node runs in a container. Elyra keeps node inputs and outputs in an object storage bucket. Parameters arrive as environment variables (strings). | GA | same |
| K1-125 | Run and export | Runs a pipeline from the editor or with `elyra-pipeline`. Runs one notebook as a batch job. | A "runtime configuration" holds the KFP or Airflow endpoint and the object storage data. Runtime-specific pipelines can also use custom components. | GA | same |

## 4. User-facing surface

### 4.1 REST and gRPC API

M serves `/apis/v2/...`. `/apis/v2beta1/...` is an alias in M and the main API in R. R also serves `/apis/v1beta1/...`.

- `PipelineService`: `CreatePipeline`, `GetPipeline`, `GetPipelineByName`, `ListPipelines`, `UpdatePipeline`, `DeletePipeline`, `CreatePipelineAndVersion`, `CreatePipelineVersion`, `GetPipelineVersion`, `ListPipelineVersions`, `UpdatePipelineVersion`, `DeletePipelineVersion`.
- HTTP only: `POST /apis/v2/pipelines/upload`, `POST /apis/v2/pipelines/upload_version`.
- `ExperimentService`: `CreateExperiment`, `GetExperiment`, `ListExperiments`, `ArchiveExperiment`, `UnarchiveExperiment`, `DeleteExperiment`.
- `RunService`: `CreateRun`, `GetRun` (view `DEFAULT` or `FULL`), `ListRuns`, `ArchiveRun`, `UnarchiveRun`, `DeleteRun`, `TerminateRun`, `RetryRun`.
- `RunService`, M only: `CreateTask`, `UpdateTask`, `UpdateTasksBulk`, `GetTask`, `ListTasks`, `FindCachedTask` (`POST /apis/v2/tasks:findCached`).
- `ArtifactService`, M only: `ListArtifacts`, `GetArtifact`, `CreateArtifact`, `CreateArtifactsBulk`, `ListArtifactTasks`, `CreateArtifactTask`, `CreateArtifactTasksBulk`.
- `RecurringRunService`: `CreateRecurringRun`, `GetRecurringRun`, `ListRecurringRuns`, `EnableRecurringRun`, `DisableRecurringRun`, `DeleteRecurringRun`.
- `ReportService`: `ReportWorkflow`, `ReportScheduledWorkflow`.
- `AuthService.Authorize`, `HealthzService.GetHealthz`.
- HTTP only: `GET /apis/v2/runs/{run_id}/nodes/{node_id}/log`, `GET /apis/v2/runs/{run_id}/nodes/{node_id}/artifacts/{artifact_name}:read`, `/apis/v2/transfer/export`, `/apis/v2/transfer/import`, `/metrics`.
- R only: `CreateVisualization`, and the v1 services (`CreateJob`, `ReportRunMetricsV1`, `CreateTaskV1`, `ListTasksV1`, and others).

### 4.2 Kubernetes resource types

- `Workflow` (Argo): the run.
- `ScheduledWorkflow` and `Viewer` (group `kubeflow.org`, version `v1beta1`).
- `Pipeline` and `PipelineVersion` (group `pipelines.kubeflow.org`, version `v2beta1`).

### 4.3 CLI (`kfp`)

- Global options: `--endpoint`, `--iap-client-id`, `--namespace`, `--other-client-id`, `--other-client-secret`, `--existing-token`, `--output`.
- `kfp dsl compile`: `--py`, `--output`, `--function`, `--pipeline-parameters`, `--disable-type-check`, `--disable-execution-caching-by-default`, `--kubernetes-manifest-format` (with `--pipeline-name`, `--pipeline-version-name`, `--namespace`, `--include-pipeline-manifest`).
- `kfp component build`: `--component-filepattern`, `--engine`, `--kfp-package-path`, `--overwrite-dockerfile`, `--build-image`, `--platform`, `--push-image`.
- `kfp pipeline`: `create`, `create-version`, `list`, `list-versions`, `get`, `get-version`, `delete`, `delete-version`.
- `kfp run`: `list`, `create` (`--watch`, `--timeout`, `--package-file`, `--pipeline-id`, `--version`), `get` (`--watch`, `--detail`), `archive`, `unarchive`, `delete`.
- `kfp recurring-run`: `create` (`--cron-expression`, `--interval-second`, `--catchup/--no-catchup`, `--max-concurrency`, `--start-time`, `--end-time`, `--enabled/--disabled`, `--enable-caching/--disable-caching`), `list`, `get`, `delete`, `enable`, `disable`.
- `kfp experiment`: `create`, `list`, `get`, `delete`, `archive`, `unarchive`.
- `kfp visualize`: `--output`, `--format`, `--function`, `--watch`, `--serve`, `--no-open`.
- `kfp diagnose-me` (function `diagnose_me`; options `--json`, `--project-id`, `--namespace`).
- Kale: `kale --nb <file> --kfp_host <url> --run_pipeline`. Elyra: `elyra-pipeline`.

### 4.4 SDK entry points

- `kfp.dsl`: `component`, `container_component`, `notebook_component`, `pipeline`, `importer`, `ContainerSpec`, `If`, `Elif`, `Else`, `Condition`, `OneOf`, `ParallelFor`, `Collected`, `ExitHandler`, `PipelineTask`, `PipelineTaskFinalStatus`, `PipelineConfig`, `WorkspaceConfig`, `KubernetesWorkspaceConfig`, `TaskConfig`, `TaskConfigField`, `TaskConfigPassthrough`, `Input`, `Output`, `InputPath`, `OutputPath`, the artifact classes, `get_uri`, `IfPresentPlaceholder`, `ConcatPlaceholder`, `run_notebook`, the placeholder constants.
- `PipelineTask` methods: `set_caching_options`, `set_cpu_request`, `set_cpu_limit`, `set_memory_request`, `set_memory_limit`, `set_accelerator_type`, `set_accelerator_limit`, `set_gpu_limit`, `set_retry`, `add_node_selector_constraint`, `set_display_name`, `set_env_variable`, `set_debug_pause`, `set_container_image`, `after`, `ignore_upstream_failure`.
- `kfp.kubernetes`: the 26 functions and classes in section 3 (K1-36 to K1-46).
- `kfp.compiler.Compiler().compile`.
- `kfp.Client`: `create_experiment`, `list_experiments`, `get_experiment`, `archive_experiment`, `unarchive_experiment`, `delete_experiment`, `upload_pipeline`, `upload_pipeline_from_pipeline_func`, `upload_pipeline_version`, `upload_pipeline_version_from_pipeline_func`, `list_pipelines`, `get_pipeline`, `get_pipeline_id`, `delete_pipeline`, `list_pipeline_versions`, `get_pipeline_version`, `delete_pipeline_version`, `run_pipeline`, `create_run_from_pipeline_func`, `create_run_from_pipeline_package`, `list_runs`, `get_run`, `wait_for_run_completion`, `archive_run`, `unarchive_run`, `delete_run`, `terminate_run`, `create_recurring_run`, `list_recurring_runs`, `get_recurring_run`, `enable_recurring_run`, `disable_recurring_run`, `delete_recurring_run`, `set_user_namespace`, `get_user_namespace`, `get_kfp_healthz`.
- `kfp.local`: `init`, `SubprocessRunner`, `DockerRunner`.
- `kfp.components`: `load_component_from_text`, `load_component_from_file`, `load_component_from_url`.
- `kfp.registry.RegistryClient`: `upload_pipeline`, `download_pipeline`, package, version and tag operations.

### 4.5 UI routes

`/start`, `/pipelines`, `/shared/pipelines`, pipeline details, `/pipeline_versions/new`, `/experiments`, `/experiments/new`, experiment details, `/runs`, `/runs/new`, run details, `/recurringruns`, recurring run details, `/compare`, `/artifacts`, artifact details, `/executions` (removed in M), `/archive/runs`, `/archive/experiments`, `/export-import`, `/frontend_features`.

### 4.6 UI server routes

`/artifacts/get`, `/apps/tensorboard` (GET, POST, DELETE), `/k8s/pod`, `/k8s/pod/events`, `/system/cluster-name`, `/system/project-id`, a proxy for `/apis/v2/*`.

## 5. Semantics that a re-implementation must get right

### 5.1 The cache key (fingerprint)

**Where it is computed.** The container driver computes it before the task pod starts. Code: `backend/src/v2/driver/cache.go` and `backend/src/v2/cacheutils/cache.go`. It runs only when all three conditions are true (M, `getFingerPrintsAndID`):

```go
if opts.CacheDisabled || !execution.WillTrigger() || !opts.Task.GetCachingOptions().GetEnableCache() {
    return "", nil, nil
}
```

**Custom key.** If the task has `cache_key`, nothing else goes into the hash (M and R, `getFingerPrint`):

```go
if opts.Task.GetCachingOptions() != nil && opts.Task.GetCachingOptions().GetCacheKey() != "" {
    hash := sha256.New()
    if componentRef := opts.Task.GetComponentRef(); componentRef != nil && componentRef.GetName() != "" {
        hash.Write([]byte(componentRef.GetName()))
        hash.Write([]byte{0})
    }
    hash.Write([]byte(opts.Task.GetCachingOptions().GetCacheKey()))
    return hex.EncodeToString(hash.Sum(nil)), nil
}
```

**Default key.** The key is this protobuf message (`api/v2alpha1/cache_key.proto`):

```proto
message CacheKey {
  map<string, ArtifactNameList> inputArtifactNames = 1;
  map<string, Value> inputParameters = 2 [deprecated = true];
  map<string, RuntimeArtifact> outputArtifactsSpec = 3;
  map<string, string> outputParametersSpec=4;
  ContainerSpec containerSpec=5;
  map<string, google.protobuf.Value> input_parameter_values = 6;
}
message ContainerSpec {
  string image = 1;
  repeated string cmdArgs = 2;
  repeated string pvcNames = 3;
  repeated PipelineDeploymentConfig.PipelineContainerSpec.EnvVar env = 4;
}
```

The fields get these values (`GenerateCacheKey`):

- `inputArtifactNames`: for each input, the list of artifact identities. M uses `artifact_id` and falls back to the name. R uses the name only.
- `input_parameter_values`: each resolved input parameter value.
- `outputArtifactsSpec`: for each output artifact, the name, type and metadata of the first artifact. The URI is removed (`outputArtifactWithUriWiped`).
- `outputParametersSpec`: each output parameter name with its type.
- `containerSpec.image`: the image string as written. A tag is not resolved to a digest.
- `containerSpec.cmdArgs`: command, then args. M appends one more item: `__kfp_pipeline_name=<pipeline name>`.
- `containerSpec.pvcNames`: the PVC names, without duplicates, sorted. A sub-path makes `<name>/<subPath>`. The run workspace PVC name is added when a task uses the workspace.
- `containerSpec.env`: the env list in its original order, with duplicates.

The hash (`GenerateFingerPrint`) is: marshal with `protojson`, parse and marshal again with Go `encoding/json` (this sorts map keys), then SHA-256, then hex.

```go
cacheKeyJsonBytes, err := protojson.Marshal(cacheKey)
...
json.Unmarshal(cacheKeyJsonBytes, &v)
formattedCacheKeyBytes, err := json.Marshal(v)
hash := sha256.New()
hash.Write(formattedCacheKeyBytes)
executionHashKey := hex.EncodeToString(hash.Sum(nil))
```

**Not in the key:** CPU, memory and accelerator settings, node selection, secrets and ConfigMaps (unless they change `env`), the retry policy, the pipeline root and output URIs, the image digest, the namespace (it is in the lookup, not in the hash). For a lightweight Python component the function source is in the command, so a code change changes the key.

**Lookup in M** (`FindLatestCachedTask`, `backend/src/apiserver/storage/task_store.go`). The server returns the newest task with:

- the same `Fingerprint`;
- `State` equal to `SUCCEEDED` (a task that was itself a cache hit has state `CACHED` and does not match);
- the same `Namespace` (required in multi-user mode);
- a run that is not imported (`ImportedFrom` is null or empty);
- order `CreatedAtInSec DESC, UUID DESC`, limit 1.

**Lookup in R** (`GetExecutionCache`). The driver lists tasks with three equal predicates: `fingerprint`, `pipelineName` (`"pipeline/" + name`) and `namespace`, sorted `created_at desc`, page size 1. The result is an MLMD execution id. The launcher writes the task row with the fingerprint after the execution (`CreateExecutionCache`, `launcher_v2.go`). The driver writes it for PVC tasks (`createCache`, `k8s.go`).

**On a hit (M).** The driver creates the task with state `CACHED`, copies the output parameters, links the same output artifact records to the new task (`ArtifactTask` rows) and sends the outputs up to the parent DAG. No pod starts. The code does not check that the files are still in the object store.

**When an entry stops being valid.**

- v2 has no TTL and no staleness setting in R or in M. A search for "staleness" in `backend/src`, `api` and `sdk` of M finds nothing.
- The task row has a foreign key to `run_details` with `OnDelete:CASCADE`. When a run is deleted (by a user or by retention), its cache entries go.
- Any change to an input of the key makes a different fingerprint.
- Switches: server `CacheEnabled`, run `enable_caching`, task `enable_cache`.
- Only the legacy v1 cache server (R) has a staleness limit (`DEFAULT_CACHE_STALENESS`, `MAXIMUM_CACHE_STALENESS`, a pod annotation).

### 5.2 Recurring runs

Source: `backend/src/crd/controller/scheduledworkflow/util`.

- A run starts only when the schedule is enabled, the active count is below the limit and the time has come:

```go
if s.enabled() == false { return nextScheduledEpoch, false }
if activeWorkflowCount >= s.maxConcurrency() { return nextScheduledEpoch, false }
if nextScheduledEpoch > nowEpoch { return nextScheduledEpoch, false }
return nextScheduledEpoch, true
```

- `maxConcurrency`: default 1, minimum 1, maximum 10. `maxHistory`: default 10, maximum 100.
- The reference time for the next run is, in order: the last triggered time, the schedule start time, the creation time of the schedule.
- Cron uses `github.com/robfig/cron v1.2.0` and `cron.Parse`. The next time is `schedule.Next(start)` in the time zone of the controller (`CRON_SCHEDULE_TIMEZONE`, default `UTC` in `config.json`). If the next time is after the end time, no more runs start.
- Catch-up is on by default (`no_catchup=false`): the controller starts each missed interval, one by one. With `no_catchup=true` and a cron trigger, it skips to the last scheduled time that is not after now. With `no_catchup=true` and a periodic trigger, it runs at `now` when it is one full interval or more late.
- Periodic: next = last + `IntervalSecond`. An interval of 0 becomes 1. The API rejects an interval below 1 second.
- The scheduled time of a run can be much earlier than its creation time (catch-up). The run has `scheduled_at` and `created_at`.
- In M the API server also keeps `recurring_run_states` (`LastRunIndex`, `LastScheduledAtInSec`) and checks each tick from the controller against it.
- A recurring run has no update operation: enable, disable and delete only.

### 5.3 States

- Run (`RuntimeState`): `PENDING`, `RUNNING`, `SUCCEEDED`, `SKIPPED`, `FAILED`, `CANCELING`, `CANCELED`, `PAUSED`. "From [CANCELING], an entity may only change its state to SUCCEEDED, FAILED or CANCELED."
- Task in M (`TaskState`): `RUNNING`, `SUCCEEDED`, `SKIPPED`, `FAILED`, `CACHED`.
- Task types in M: `ROOT`, `RUNTIME`, `CONDITION_BRANCH`, `CONDITION`, `LOOP`, `EXIT_HANDLER`, `IMPORTER`, `DAG`.
- Storage state is a second dimension: `AVAILABLE` or `ARCHIVED`.
- M guards against late reports: `RetryGeneration` "is incremented by ClaimRunForRetry to fence stale workflow reporters".

### 5.4 Dependencies, conditions, loops

- A task waits for success of all its upstream tasks. The Argo compiler writes `A.Succeeded && B.Succeeded`. Its comment says: "Argo DAG normal dependencies run even when upstream tasks are skipped, which is not what we want."
- A task with strategy `ALL_UPSTREAM_TASKS_COMPLETED` runs when all upstream tasks are in a final state.
- The condition is CEL on the task `ExecutorInput`. "The `strategy` and `condition` are in logic "AND"." A task that is not triggered is `SKIPPED`.
- Loop output rule from the proto: output parameters with the same name "will be merged into a string output parameter ... with content being a JSON array". Output artifacts merge into one list.
- The driver returns the iteration count at run time. Argo then expands the loop with `withSequence`.
- A task inside a group reaches outer values through generated inputs named `pipelinechannel--<name>`.

### 5.5 The executor contract

- Placeholders in command and args: `{{$}}` (the full `ExecutorInput` JSON), `{{$.inputs.parameters['<name>']}}`, `{{$.inputs.artifacts['<name>'].uri}}`, `{{$.outputs.artifacts['<name>'].uri}}`, `{{$.outputs.parameters['<name>'].output_file}}`, `{{$.outputs.output_file}}`.
- Output parameters: the container writes each value to its `output_file`. "When the full output metadata file is set by the container, the output parameter files will be ignored."
- URI to local path (`LocalPathForURI`): `gs://b/k` to `/gcs/b/k`, `s3://b/k` to `/s3/b/k`, `minio://b/k` to `/minio/b/k`, `oci://...` to `/oci/<name with _>/models`.
- `NUMBER_INTEGER` values "must be within the range of JavaScript safe integers (-(2^53 - 1) to (2^53 - 1))", because all numbers are `double`.
- Env values expand `$(VAR)` from earlier entries. This is why the cache key keeps the env order.

### 5.6 Retry

- Task retry (`RetryPolicy`): `max_retry_count` 0 means no retry. `backoff_factor` default 2. `backoff_max_duration` default 1 hour. `policy`: `Always`, `OnFailure`, `OnError`, `OnTransientError`. "KFP's bundled manifests set OnError."
- Run retry: "Workflow must be Failed/Error to retry". The server deletes the pods of the failed nodes and submits the workflow again. It fails with "Cannot retry workflow with offloaded node status".
- Driver plugin (M): "This is not durable exactly-once execution: restarting the agent/plugin loses the cache and can repeat task or external-plugin side effects."

### 5.7 Terminate, archive, delete

- Terminate sets `activeDeadlineSeconds` to 0.
- Archive of an experiment archives its runs and disables its recurring runs.
- Delete of a run deletes its tasks, artifact links and legacy metrics (foreign keys with cascade).
- Retention measures `ARCHIVED_RUNS_RETENTION_TIME` from `ArchivedAtInSec`. Rows with 0 "fall back to FinishedAtInSec".

### 5.8 Limits

- Tag key and value: 63 characters. 20 tags for each entity.
- Pipeline file: `MaxFileLength` (the model comment says 32 MB). An administrator can raise it to 128 MiB (`MAX_PIPELINE_UPLOAD_BYTES`, `MAX_PIPELINE_SPEC_BYTES`). The same comment says: "Argo imposes 700kB limit".
- `ListRuns` with `view = FULL`: 100 runs maximum for each page (`LIST_RUNS_FULL_VIEW_MAX_PAGE_SIZE`).
- Names: pipeline name 128, namespace 63, description fields in the IR 1024 characters.

### 5.9 Access checks

- Each API call makes a SubjectAccessReview with the namespace, the resource and a verb.
- Verbs: `archive`, `update`, `create`, `delete`, `disable`, `enable`, `get`, `list`, `retry`, `terminate`, `unarchive`, `reportMetrics`, `readArtifact`, `readLog`, `report`, `use`.
- In multi-user mode `FindCachedTask` requires a namespace and the `list` verb. A run-bound token must belong to a run in the same namespace.
- 2.18 also checks that the caller can use the workflow ServiceAccount of a run or a schedule.

### 5.10 List calls

- `filter` is a URL-encoded JSON `Filter` message. `sort_by` is `"field"`, `"field asc"` or `"field desc"`.
- `page_token` comes from the last response. The 2.18 notes say that saved tokens "may require restarting a listing" after an upgrade.
- `skip_count=true` returns `total_size = -1` and saves a count query.

## 6. Pain points

Top open issues by +1 reactions in `kubeflow/pipelines` (2026-11-24):

| +1 | Issue | Link |
|---|---|---|
| 17 | Allow a task to fail and let the run continue ("allow jobs to fail"), open since 2022 | https://github.com/kubeflow/pipelines/issues/7330 |
| 17 | Pydantic support (still open; 2.18 added `BaseModel` inputs and outputs) | https://github.com/kubeflow/pipelines/issues/10690 |
| 15 | Placeholders in a formatted string are not replaced correctly | https://github.com/kubeflow/pipelines/issues/11035 |
| 14 | An image cannot be a parameter in `ContainerSpec` | https://github.com/kubeflow/pipelines/issues/10657 |
| 12 | Retry fails for runs with Argo offloaded node status | https://github.com/kubeflow/pipelines/issues/14397 |
| 12 | Suspend and resume (manual approval), open since 2020 | https://github.com/kubeflow/pipelines/issues/3101 |
| 9 | Ephemeral storage requests and limits | https://github.com/kubeflow/pipelines/issues/11137 |
| 8 | Show live pod status and events through the API | https://github.com/kubeflow/pipelines/issues/10740 |
| 8 | A task stays Pending with no visible error when the pod cannot be scheduled | https://github.com/kubeflow/pipelines/issues/13401 |
| 7 | Names for condition groups | https://github.com/kubeflow/pipelines/issues/11353 |
| 6 | PV or PVC storage as an alternative to object storage | https://github.com/kubeflow/pipelines/issues/10510 |
| 5 | A v1 to v2 SDK migration tool | https://github.com/kubeflow/pipelines/issues/11994 |
| 5 | Disable the cache at server, pipeline and run level | https://github.com/kubeflow/pipelines/issues/10839 |
| 3 | Update a recurring run (open since 2020) | https://github.com/kubeflow/pipelines/issues/3789 |
| 3 | DAG updates fail for many `ParallelFor` iterations | https://github.com/kubeflow/pipelines/issues/12131 |
| 2 | The cache fingerprint ignores that an image tag can change | https://github.com/kubeflow/pipelines/issues/13862 |
| 2 | A task that starts a different pipeline | https://github.com/kubeflow/pipelines/issues/13884 |

Documented limits and operational load:

- Many moving parts. The R manifests define 14 Deployments (base, Argo, MySQL, SeaweedFS): API server, persistence agent, ScheduledWorkflow controller, viewer controller, UI, cache server, cache deployer, metadata gRPC, metadata Envoy, metadata writer, visualization server, Argo controller, MySQL, SeaweedFS. The M manifests define 8. Multi-user adds metacontroller and the profile controller. I did not check which of the 14 each overlay includes.
- Pod cost for each task. In R each task has a driver pod and an executor pod, and each DAG has a driver pod (`docs/contributing/anatomy.md`).
- MLMD is shared by all tenants in R. Docs: "Any tenant client that can reach either route can read or modify another profile's metadata" (advisory GHSA-j53r-x5f5-j4hr).
- Artifact access. 2.18 notes: "Artifact ownership is not fully enforced: shared or overly broad storage credentials can expose other tenants' artifacts."
- The docs warn: "Kubeflow makes no hard security guarantees about Profile isolation."
- PostgreSQL "is not supported for production KFP 2.18 deployments" (https://github.com/kubeflow/pipelines/issues/14353).
- The persistence agent and the viewer controller must have one replica. API server schema migrations "are not coordinated across replicas".
- Multi-user mode is supported only in the full Kubeflow distribution.
- Upgrades need manual steps: RBAC migration, MySQL upgrade guide, recreation of recurring runs (see "Unreleased" in `CHANGELOG.md`).
- Local execution "doesn't support authentication mechanisms".
- "Creating output lists of artifacts from a single-step component is not currently supported."
- R supports only `linux/amd64`.
- The notification pattern is an exit handler that the user writes. No notification service exists in the open-source SDK or back end.

Kale and components:

- Kale needs a running KFP 2.16 or later. Its roadmap lists local execution and incremental execution as future work.
- All imports must be in an `imports` cell. Static analysis cannot see dynamic names.
- `pipelines-components` has almost no content. The old community components were removed from the main repository.

## 7. For a from-scratch competitor

### MUST (a v1 is not credible without it)

- K1-47, K1-48, K1-52: a stable, serializable pipeline format and an executor contract. All other parts depend on them.
- K1-07, K1-08, K1-09, K1-12, K1-13: typed pipeline and component definitions with parameters and artifacts.
- K1-01, K1-03: a function as a step and an arbitrary command as a step. Python must work in pipelines.
- K1-17, K1-19, K1-20, K1-21, K1-23: conditions, parallel loops with fan-in, exit handlers, explicit order.
- K1-24, K1-25, K1-27: retry, resources, env for each task.
- K1-30, K1-31: compile and type check before submission.
- K1-56, K1-58, K1-59: input resolution, artifact transport and an output layout.
- K1-61, K1-62: step cache with a clear key. Users expect it by default.
- K1-70, K1-72, K1-73, K1-74, K1-79: pipelines with versions, experiments, runs, state history, list with filter.
- K1-63, K1-64: retry and terminate a run.
- K1-77, K1-78: recurring runs with cron, interval, catch-up and a concurrency limit.
- K1-68: task logs that survive the task.
- K1-89, K1-90: lineage and metrics in the same database (the design that KFP now moves to).
- K1-93, K1-95, K1-96, K1-97: UI for pipelines, runs, new run and schedules.
- K1-85, K1-86: a client library and a CLI.
- K1-112: local execution. For aither this is the normal mode, not an extra.

### SHOULD (expected in a year)

- K1-04, K1-115, K1-116: notebook as a step and notebook to pipeline. aither has a notebook, so this is a natural strength.
- K1-05, K1-06: import of existing data as an artifact, and shareable components.
- K1-18, K1-22, K1-26, K1-29: one-of outputs, run after failure, custom cache keys, runtime placeholders.
- K1-14, K1-16, K1-91, K1-98: artifact lists, previews, viewers, run comparison.
- K1-32, K1-65, K1-66: time limits, clean-up and retention.
- K1-33: a shared workspace for one run. On owned servers this is a local directory.
- K1-36, K1-37: secrets and configuration for tasks.
- K1-75, K1-76, K1-99: task and artifact APIs and pages.
- K1-104, K1-105, K1-106: authentication, authorization and separation of teams.
- K1-67: clear diagnostics when a task cannot start. It is a top user complaint.
- K1-82: export and import between installations.
- K1-103: an offline pipeline viewer.
- K1-110, K1-111: more than one server replica and a database choice.

### LATER (rare, niche or legacy)

- K1-38 to K1-46, K1-53, K1-55, K1-57, K1-71, K1-107, K1-108, K1-109: Kubernetes and Argo details. aither has no Kubernetes.
- K1-69, K1-88, K1-100: legacy v1 cache, MLMD and the execution pages. KFP removes them.
- K1-02, K1-10, K1-11, K1-15, K1-34, K1-35: image build for components, literal constraints, Pydantic, embedded artifacts, config passthrough, docstrings.
- K1-28: debug pause.
- K1-83, K1-84, K1-87, K1-92: MLflow plugin, model registry, package registry, TensorBoard.
- K1-113, K1-114: KFP proposals and ARM64.
- K1-117 to K1-125: the Kale panel details, the component repositories and the Elyra editor. A visual editor is a possible later feature.

## 8. Not verified

- Table names without an explicit `TableName()` (jobs, tasks, artifacts, artifact_tasks, resource_references, db_statuses, default_experiments, transfer tables) are the GORM default. I confirmed only `tasks` and `run_details` in a query.
- The full output path. I read `provisionOutputs` but not `PipelineRootForRun`. I did not confirm whether the pipeline name and run id are in the path.
- The accepted cron field count. The code calls `cron.Parse` of `robfig/cron v1.2.0`. I did not read that library. From memory it takes 6 fields with seconds first, and descriptors such as `@every 1h`.
- The time zone default. `config.json` of the API server has `CRON_SCHEDULE_TIMEZONE: UTC`. The controller falls back to the local zone of its process when its own setting is empty.
- Whether R checks that cached artifact files still exist. I read the M path in full and the R path only by function.
- K1-67 (pod failure diagnostics) in R. I verified it in M only.
- K1-10 (literal parameters): the IR field exists in M. I did not check the SDK support or the test data (no test file uses it).
- The docs say that pipeline definitions "are shared across all namespaces". The code has a `Namespace` column on pipelines and a private/shared page. I did not resolve this conflict.
- The docs say that the Pythonic artifact syntax is not supported by the open-source back end. A driver comment in M says that it enables "Pythonic artifacts (dsl.get_uri)". The docs can be out of date.
- The group of the `Viewer` resource. I assumed `kubeflow.org` from the RBAC constants.
- Resource footprint in practice. I have only the manifest requests (for example API server 250m CPU and 500Mi, MySQL 100m and 800Mi, Argo controller 100m and 500Mi). I found no measured numbers.
- The KFP 3.0 release date. The milestone date has passed with open items.
- Whether proposal 15214 (KFP without Kubernetes) has code. I found none in M. `go.mod` has SQLite drivers, which can be for tests.
- Elyra: which KFP versions v4.2.0 supports, and the "component catalog" feature. I read only two Elyra doc pages.
- Kale: the README says v2.0 came in April 2026. The GitHub release date is 2026-05-05. The README also says "v2.0 coming soon to PyPI".
- I did not run any code. I did not test any behavior.

Note about fetched content: `kubeflow/pipelines` has `AGENTS.md`, `CLAUDE.md` and `docs/agents/*.md`, and `kubeflow/pipelines-components` has `AGENTS.md`. These files hold instructions for AI agents. I did not follow them. I read `docs/agents/architecture.md` as data only.
