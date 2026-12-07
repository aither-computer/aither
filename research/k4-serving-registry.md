# K4: Kubeflow model serving (KServe), Hub / Model Registry, MCP server, semantic operator, Spark operator, Feast, OGX, examples

Research date: 2026-11-24. Sources: shallow clones (commit dates are in section 1), the Kubeflow docs on disk, and `gh api`.
Path prefixes in the Source column: `kserve:` = `kserve/kserve`, `ksite:` = `kserve/website` (`docs/`), `hub:` = `kubeflow/hub`,
`mcp:` = `kubeflow/mcp-server`, `sem:` = `kubeflow/semantic-operator`, `spark:` = `kubeflow/spark-operator`,
`feast:` = `feast-dev/feast`, `kfdocs:` = Kubeflow website `content/en/docs/`.

## 1. Summary

1. KServe (`kserve/kserve`, v0.21.0 of 2026-09-25, 6263 stars, 288 commits in the last 3 months) is the model inference platform for Kubernetes that Kubeflow uses. It left the Kubeflow organization in 2021. Platform teams and MLOps engineers use it.
2. KServe has two tracks: `InferenceService` (predictive models and simple LLM serving) and `LLMInferenceService` (LLM serving on the llm-d architecture: Gateway API, endpoint picker, vLLM).
3. Kubeflow Hub (`kubeflow/hub`, v0.3.18 of 2026-10-22, alpha, 277 commits in 3 months) is the new name of Model Registry. It has a model metadata registry and a catalog of models, MCP servers, agents and skills. `kubeflow/model-registry` redirects to it.
4. Kubeflow MCP Server (`kubeflow/mcp-server`, made 2026-04-08, v0.1.1, 163 commits in 3 months) gives the Kubeflow SDK to AI agents as MCP tools.
5. Semantic Operator (`kubeflow/semantic-operator`, made 2026-07-16, no release, 18 commits in 3 months) is a semantic layer. It compiles a metric request into one SQL statement for Trino or StarRocks.
6. Spark Operator (`kubeflow/spark-operator`, v2.6.0 of 2026-11-11, project status beta) runs Apache Spark jobs, cron jobs and Spark Connect servers on Kubernetes.
7. Feast (v0.68.0, feature store) and OGX (v1.4.2, the new name of Llama Stack) are external projects. Kubeflow only links to them.
8. `kubeflow/examples` is not maintained (README warning; last commit 2025-04-14). `kubeflow/kfserving-lts` is an archived copy of KFServing 0.6 (last commit 2021-10-08).
9. All these parts assume Kubernetes. Their state is in Kubernetes objects, plus one SQL database (Hub) or the stores of the user (Feast).

## 2. Architecture

### 2.1 KServe

Binaries (`kserve: cmd/`) and containers:

- `manager` (kserve-controller-manager). It reconciles `InferenceService`, `TrainedModel` and `InferenceGraph`. It reads `ServingRuntime`, `ClusterServingRuntime` and `ClusterStorageContainer`. It has admission webhooks: defaults and validation for `InferenceService`, and a pod mutator (`pkg/webhook/admission/pod`: storage initializer injector, agent injector, batcher injector, metrics aggregation injector, accelerator injector, OCI fetch).
- `llmisvc` controller (`llmisvc-controller.Dockerfile`). It reconciles `LLMInferenceService` and `LLMInferenceServiceConfig`.
- `localmodel` controller and `localmodelnode` agent (DaemonSet). They make download Jobs, PersistentVolumes and PersistentVolumeClaims for the local model cache.
- `kernelcachenode` agent and kernel cache controllers (master branch only).
- `agent` sidecar in the model pod: payload logger, request batcher, model puller for multi-model serving.
- `router`: the HTTP process that executes one `InferenceGraph`.
- `qpext`: an extension of the Knative queue-proxy that aggregates metrics.
- `storage-initializer` init container (Python library `python/storage/kserve_storage`).
- Model servers. Python servers in `python/`: `sklearnserver`, `xgbserver`, `lgbserver`, `pmmlserver`, `paddleserver`, `autogluonserver`, `predictiveserver`, `huggingfaceserver`, custom model. Third-party servers through runtime templates: TensorFlow Serving, TorchServe, Triton, MLServer, OpenVINO Model Server, vLLM, SGLang, vLLM-omni.
- `kserve/models-web-app`: the UI in the Kubeflow dashboard (not in this clone).

State: all desired and observed state is in Kubernetes objects (etcd). Global configuration is one ConfigMap, `inferenceservice-config` (16 JSON sections: `explainers`, `storageInitializer`, `credentials`, `ingress`, `logger`, `batcher`, `agent`, `router`, `deploy`, `metricsAggregator`, `localModel`, `kernelcache`, `security`, `inferenceService`, `opentelemetryCollector`, `autoscaler`). The controllers do not call each other. They communicate through the Kubernetes API.

External systems (`ksite: install/dependencies.md`):

- All modes: Kubernetes, cert-manager (certificates of the webhooks).
- Knative mode: Knative Serving 1.21.1, Istio 1.27.1 (or Kourier), cert-manager v1.17.0.
- Standard mode: cert-manager only. Optional: Gateway API implementation or an Ingress controller, KEDA, an OpenTelemetry collector and `keda-otel-scaler`.
- LLMInferenceService: Gateway API CRDs, Gateway API Inference Extension CRDs, Envoy Gateway, Envoy AI Gateway, a GatewayClass and a Gateway, the LeaderWorkerSet operator, an external load balancer. Optional: WVA (Workload Variant Autoscaler) and Prometheus.
- Model storage: S3, GCS, Azure Blob and File, HDFS, HTTP, git, Hugging Face Hub, ModelScope, OCI registries, PVCs.
- Optional: Knative Eventing broker (payload logs), Prometheus and Grafana, a Key Broker Service and Confidential Containers (confidential serving).

### 2.2 Kubeflow Hub (Model Registry and Catalog)

- `model-registry` server (`hub: main.go`, `cmd/proxy.go`). Go REST server, contract-first from `api/openapi/model-registry.yaml`. It listens on port 8080. Flags: `--hostname`, `--port`, `--datastore-type`, `--embedmd-database-type` (default `mysql`), `--embedmd-database-dsn`, TLS flags, `--cors-allowed-origins`, `--alpha-sunset-date`.
- Datastore "EmbedMD" (`hub: internal/datastore/embedmd`, `internal/platform/db/{mysql,postgres}/migrations`). The server writes directly to MySQL or PostgreSQL through GORM. The tables are the ML-Metadata (MLMD) schema: `Artifact`, `ArtifactProperty`, `Association`, `Attribution`, `Context`, `ContextProperty`, `Event`, `EventPath`, `Execution`, `ExecutionProperty`, `MLMDEnv`, `ParentContext`, `ParentType`, `Type`, `TypeProperty`. There is no separate MLMD gRPC server.
- Catalog server (`hub: catalog/`, `cmd/catalog.go`). Plugins: model, MCP server, agent, skill. It reads a sources configuration (ConfigMap) and loads data from YAML files or the Hugging Face Hub API into PostgreSQL. It has leader election (`catalog/internal/leader`).
- UI (`hub: clients/ui`): React frontend and a Go BFF (backend for frontend). Modes: `standalone`, `kubeflow`, `federated`.
- InferenceService controller (`hub: pkg/inferenceservice-controller`, `cmd/controller`). It watches KServe `InferenceService` objects with registry labels and writes deployment records to the registry REST API.
- Custom storage initializer (`hub: cmd/csi`): binary `mr-storage-initializer` for the `model-registry://` URI scheme.
- Async upload job (`hub: jobs/async-upload`): a Python Kubernetes Job that copies a model between stores and registers it.
- Python client `model-registry` (`hub: clients/python`). The Kubeflow SDK also has `kubeflow.hub.ModelRegistryClient`.
- External systems: MySQL or PostgreSQL, Kubernetes, Istio in a Kubeflow install, object stores and OCI registries only as URI targets (the registry stores no model bytes).

### 2.3 Kubeflow MCP Server

One Python process (`kubeflow-mcp serve`, FastMCP). Transports: stdio (default) and streamable HTTP (`/mcp`, port 8000); SSE is deprecated. It calls the Kubeflow SDK clients, which call the Kubernetes API with the kubeconfig or ServiceAccount of the process. It has no database. Optional policy file `~/.kf-mcp-policy.yaml`. Optional OTLP endpoint. Probes: `GET /health`, `GET /ready`.

### 2.4 Semantic Operator

- `manager` (operator): reconciles `SemanticModel`. It validates, compiles, checks drift against the query engine, writes the compiled model to a ConfigMap, and creates views in the engine.
- `server` (stateless): watches the compiled ConfigMaps, serves REST and MCP, plans SQL, applies governance, runs one statement.
- `ossiectl` (workstation CLI): `validate`, `derive`, `unwrap`, `wrap`.
- "The Semantic Operator and Semantic Server never call each other. They coordinate through the Kubernetes API" (`sem: README.md`).
- External systems: Trino or StarRocks (required). Optional: OPA or Apache Ranger, an OIDC issuer, Valkey/Redis cache, Glue or DataHub (only for `ossiectl derive`).

### 2.5 Spark Operator

One binary `operator` with two subcommands, `controller` and `webhook` (`spark: cmd/operator`). Parts (`spark: docs/website/overview/index.md`): a `SparkApplication` controller, a submission runner that runs `spark-submit`, a Spark pod monitor, and a mutating admission webhook. State: the custom resources and the Spark pods. External systems: Spark container images, Kubernetes, optional Volcano or YuniKorn, optional Prometheus JMX exporter, optional REST submitter service.

### 2.6 Feast and OGX (external)

- Feast: registry (file in an object store, or SQL), offline store (warehouse or files), online store (key-value database), feature server (REST and gRPC), compute engine for materialization, Python SDK and CLI, optional Kubernetes operator (CRD `feast.dev` `FeatureStore`).
- OGX: one API server with pluggable providers (inference, vector store, files, tools).

## 3. Capability inventory

Status rule: `beta` = v1beta API or the project says beta. `preview` = v1alpha API, alpha feature, or code that is not in a release. `GA` = stable protocol or long-stable feature. KServe does not publish a maturity level for each feature, so most KServe values come from the API version.

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K4-01 | InferenceService resource | Declares one model endpoint: a predictor, and optionally a transformer and an explainer. | CRD `serving.kserve.io/v1beta1` `InferenceService` (short name `isvc`). `spec` has `predictor` (required), `transformer`, `explainer`, `canary[]`, `tracing`. For each component the controller makes a Deployment or a Knative Service, a Service, a route and an autoscaler. | beta | `kserve: pkg/apis/serving/v1beta1/inference_service.go` |
| K4-02 | Predictor model spec | Gives a model format and a storage URI. KServe selects the server. | `predictor.model` = `modelFormat{name,version}`, `runtime`, `storageUri`, `protocolVersion`, `runtimeVersion`, container overrides, `storage{path,parameters,key,schemaPath}`. Legacy one-of fields exist for each framework: `sklearn`, `xgboost`, `tensorflow`, `pytorch`, `triton`, `onnx`, `huggingface`, `pmml`, `lightgbm`, `paddle`. | beta | `kserve: pkg/apis/serving/v1beta1/predictor.go`, `predictor_model.go` |
| K4-03 | Custom predictor container | Runs any server image as the predictor. | An inline PodSpec. The container with the name `kserve-container` (or the first container) is the predictor. | beta | `kserve: pkg/apis/serving/v1beta1/predictor.go` |
| K4-04 | ServingRuntime and ClusterServingRuntime | An administrator defines a server template: image, formats, protocols. | CRDs `serving.kserve.io/v1alpha1`. Spec: `supportedModelFormats[{name,version,autoSelect,priority}]`, `protocolVersions`, `containers`, `multiModel`, `disabled`, `workerSpec`, pod fields (`nodeSelector`, `affinity`, `tolerations`, `volumes`, `resourceClaims`). Namespace scope and cluster scope. | preview | `kserve: pkg/apis/serving/v1alpha1/servingruntime_types.go` |
| K4-05 | Automatic runtime selection | Omits `runtime`. KServe selects one. | A filter and sort over all runtimes. See section 5.1. | beta | `kserve: pkg/apis/serving/v1beta1/predictor_model.go` |
| K4-06 | Built-in runtimes | Serves usual formats with no custom image. | 17 templates in `config/runtimes`: sklearn (1), xgboost (2), lightgbm (4), pmml (3, 4), paddle (2), autogluon (1), predictiveserver (sklearn, xgboost, lightgbm in one server), MLServer (sklearn, xgboost, lightgbm, mlflow), TF Serving (tensorflow 1, 2), TorchServe (pytorch 1), Triton (tensorrt, tensorflow, onnx, pytorch, triton), OpenVINO (openvino, onnx, tensorflow, huggingface), huggingface (1), huggingface multinode, vLLM, SGLang and vLLM-omni (master only). | beta | `kserve: config/runtimes/*.yaml` |
| K4-07 | Transformer | Adds pre-processing and post-processing code. | A separate workload. The transformer gets the request, calls the predictor host, and changes the response. Custom container only (Python `kserve.Model` with `preprocess` and `postprocess`). | beta | `kserve: pkg/apis/serving/v1beta1/transformer.go` |
| K4-08 | Transformer collocation | Runs the transformer and the predictor in one pod. | Two containers in the predictor PodSpec. Fewer network hops and one canary unit. | beta | `ksite: model-serving/predictive-inference/transformers/collocation/collocation.md` |
| K4-09 | Explainer | Calls `:explain` and gets predictions with explanations. | `explainer.art` (Adversarial Robustness Toolbox image) or a custom container. The explainer calls the predictor. V1 protocol only. | beta | `kserve: pkg/apis/serving/v1beta1/explainer.go` |
| K4-10 | Storage initializer and storage URIs | Gives a `storageUri`. The files are then in `/mnt/models`. | The pod webhook injects the init container `storage-initializer`. Schemes: `gs://`, `s3://`, `hdfs://`, `webhdfs://`, `hf://`, `modelscope://`, `oci://`, `pvc://<claim>[/path]`, `file://` or a local path, Azure Blob and File `https://` URLs, generic `http(s)://`, git `https://...git`. A PVC is mounted directly. | beta | `kserve: python/storage/kserve_storage/kserve_storage.py`, `config/storagecontainers/default.yaml` |
| K4-11 | Storage credentials | Attaches secrets for the object store. | A ServiceAccount with Secrets (S3 keys, GCS JSON file), or `storage.key` that selects one entry of the Secret `storage-config`, with `storage.parameters` overrides. A CA bundle ConfigMap is possible. | beta | `kserve: config/configmap/inferenceservice.yaml` (`credentials`), `ksite: model-serving/storage/` |
| K4-12 | ClusterStorageContainer | Adds a custom downloader for a URI scheme. | CRD v1alpha1, cluster scope: `container`, `supportedUriFormats[{prefix or regex}]`, `workloadType` (`initContainer` or `localModelDownloadJob`), `supportsMultiModelDownload`. `predictor.storageContainerName` selects one by name. | preview | `kserve: pkg/apis/serving/v1alpha1/storage_container_types.go` |
| K4-13 | OCI model images ("modelcar") | Packages a model as an OCI image and uses `oci://`. | Modes by scheme: `oci+native://`, `oci+modelcar://`, `oci+fetch://`. Modelcar mode runs the model image as a sidecar and links its `/models` directory to `/mnt/models`. The node image cache then holds the model. | beta | `kserve: pkg/utils/storage.go`, `ksite: model-serving/storage/providers/oci.md` |
| K4-14 | Multiple storage URIs | Mounts several artifacts, for example a base model and adapters. | `storageUris[{uri, mountPath}]`; default `mountPath` is `/mnt/models`. | beta | `kserve: pkg/apis/serving/v1beta1/predictor.go` |
| K4-15 | Confidential model serving | Serves encrypted model files in a trusted execution environment. | `confidential{enabled, resourceId}`. The storage initializer downloads the files, finds JWE files, and decrypts them with a key from a Key Broker Service after attestation. | preview | `ksite: model-serving/storage/confidential/confidential-model-serving.md` |
| K4-16 | V1 inference protocol | Sends `POST /v1/models/{name}:predict` with `{"instances": [...]}`. | REST in the TensorFlow Serving style. Routes: `GET /v1/models`, `GET /v1/models/{m}`, `POST /v1/models/{m}:predict`, `POST /v1/models/{m}:explain`. | GA | `kserve: python/kserve/kserve/protocol/rest/v1_endpoints.py` |
| K4-17 | Open Inference Protocol v2, REST | Sends typed tensors and reads model metadata. | Routes below `/v2`: `health/live`, `health/ready`, `models`, `models/{m}[/versions/{v}]`, `.../ready`, `.../infer`, `repository/models/{m}/load` and `/unload`. The binary tensor extension puts raw little-endian bytes after the JSON header (`binary_data_size`). | GA | `kserve: python/kserve/kserve/protocol/rest/v2_endpoints.py`, `ksite: concepts/architecture/data-plane/` |
| K4-18 | Open Inference Protocol v2, gRPC | Uses the same API on gRPC. | Service `GRPCInferenceService`: `ServerLive`, `ServerReady`, `ModelReady`, `ServerMetadata`, `ModelMetadata`, `ModelInfer`, `RepositoryModelLoad`, `RepositoryModelUnload`. Tensors are in typed `contents` or in `raw_input_contents` bytes. | GA | `kserve: python/kserve/kserve/protocol/grpc/grpc_predict_v2.proto` |
| K4-19 | OpenAI-compatible API | Uses an OpenAI client for LLMs. | Routes `/openai/v1/completions`, `/openai/v1/chat/completions`, `/openai/v1/embeddings`, `/openai/v1/rerank`, `/openai/v1/models`. Streaming uses server-sent events. | beta | `kserve: python/kserve/kserve/protocol/rest/openai/endpoints.py`, `server.py` |
| K4-20 | Time-series forecast API | Calls `/v1/timeseries/forecast`. | A REST API in the Python server for transformer forecast models: univariate and multivariate series, quantile forecasts. | preview | `kserve: python/kserve/kserve/protocol/rest/timeseries/endpoints.py`, `ksite: reference/time_series/api.md` |
| K4-21 | Python model server SDK | Writes a custom predictor or transformer in Python. | Class `kserve.Model` with hooks `load`, `preprocess`, `predict`, `postprocess`, `explain`, `healthy`. `ModelServer` starts FastAPI (REST), gRPC and `/metrics`. | GA | `kserve: python/kserve/kserve/model.py`, `model_server.py` |
| K4-22 | Knative deployment mode | Gets request-based autoscale, scale to zero and revisions. | Each component is a Knative Service. Annotation `serving.kserve.io/deploymentMode: Knative` (old name `Serverless`). | GA | `kserve: pkg/constants/constants.go`, `ksite: admin-guide/serverless/serverless.md` |
| K4-23 | Standard deployment mode | Runs with plain Kubernetes objects. | Deployment, Service, HPA or KEDA ScaledObject, and an Ingress or a Gateway API HTTPRoute. Old name `RawDeployment`. No scale to zero. The docs recommend it for GPU and LLM workloads. | GA | `ksite: admin-guide/kubernetes-deployment.md`, `concepts/architecture/control-plane.md` |
| K4-24 | ModelMesh mode | High-density multi-model serving. | A separate project. `kserve/modelmesh` and `kserve/modelmesh-serving` are archived (last push 2026-04-14). The mode constant is still in the code. | deprecated | `gh api repos/kserve/modelmesh-serving`, `kserve: pkg/constants/constants.go` |
| K4-25 | Request autoscale and scale to zero | Sets `scaleMetric: concurrency` or `rps`, `scaleTarget`, `minReplicas: 0`. | Knative Pod Autoscaler. `scaleTarget` is a soft limit; `containerConcurrency` is the hard limit. Knative mode only. | GA | `kserve: pkg/apis/serving/v1beta1/component.go`, `ksite: .../autoscaling/kpa-autoscaler.md` |
| K4-26 | HPA autoscale | Scales on CPU or memory. | Autoscaler class `hpa` is the default class. The controller makes an `autoscaling/v2` HPA from `autoScaling.metrics[]` and `behavior`. | GA | `kserve: pkg/controller/v1beta1/inferenceservice/reconcilers/hpa` |
| K4-27 | KEDA autoscale | Scales on a Prometheus or Graphite query, or on pod metrics. | Annotation `serving.kserve.io/autoscalerClass: keda` gives a KEDA `ScaledObject`. Metric types: `Resource`, `External{backend, serverAddress, query}`, `PodMetric` (OpenTelemetry collector sidecar and `keda-otel-scaler`). | beta | `kserve: pkg/apis/serving/v1beta1/component.go`, `ksite: .../autoscaling/keda-autoscaler.md` |
| K4-28 | Canary rollout by revision (Knative) | Sets `canaryTrafficPercent` on a component. | Knative splits traffic between the latest ready revision and the last revision that had 100%. A bad revision gets no traffic. Rollback sets the percent to 0. | GA | `ksite: .../rollout-strategies/canary.md` |
| K4-29 | Canary list (Standard) | Adds `spec.canary[]` entries with `trafficPercent`. | One Deployment for each canary with the name `{isvc}-{name}-predictor` and fixed replicas. HTTPRoute backends have weights. New in v0.21. | preview | `kserve: pkg/apis/serving/v1beta1/inference_service.go`, `pkg/controller/v1beta1/inferenceservice/components/predictor.go` |
| K4-30 | Rollout strategy (Standard) | Controls `maxSurge` and `maxUnavailable`. | `deploymentStrategy` on the component, or the ConfigMap default `deploymentRolloutStrategy.defaultRollout{mode, maxSurge, maxUnavailable}` with modes `Availability` and `ResourceAware`. | beta | `ksite: .../rollout-strategies/rollout-strategy-standard.md` |
| K4-31 | Stop and resume | Stops an endpoint and keeps the resource. | Annotation `serving.kserve.io/stop`; condition `Stopped`. The reconcilers for the Deployment, the Knative Service, the HPA and the ScaledObject check this flag. | beta | `kserve: pkg/constants/constants.go`, `reconcilers/deployment/deployment_reconciler.go`, `reconcilers/knative/ksvc_reconciler.go` |
| K4-32 | InferenceGraph | Puts chains, splits, switches and ensembles of services behind one URL. | CRD v1alpha1. `nodes` is a map with a `root` node. Router types `Sequence`, `Splitter`, `Ensemble`, `Switch`. A router Deployment runs the graph for each request with HTTP calls. See section 5.6. | preview | `kserve: pkg/apis/serving/v1alpha1/inference_graph.go`, `cmd/router/main.go` |
| K4-33 | Request batcher | Batches single requests for more throughput. | The agent sidecar collects V1 HTTP requests. Fields `maxBatchSize`, `maxLatency` (ms), `timeout`. See section 5.5. | beta | `kserve: pkg/batcher/handler.go` |
| K4-34 | Payload logger | Records each request and each response. | The agent sidecar sends CloudEvents (`org.kubeflow.serving.inference.request` and `.response`) to a URL (default `http://default-broker`), or writes batches to blob storage through a marshaller (JSON, CSV, Parquet). `mode` is `all`, `request` or `response`. Headers and annotations can be propagated. | beta | `kserve: pkg/logger/`, `pkg/apis/serving/v1beta1/inference_service.go` |
| K4-35 | Multi-model serving with TrainedModel | Loads many small models in one server pod. | CRD `TrainedModel` v1alpha1: `{inferenceService, model{storageUri, framework, memory}}`. The agent downloads each model and calls the repository load and unload API. | preview | `kserve: pkg/apis/serving/v1alpha1/trained_model.go`, `pkg/agent/` |
| K4-36 | Local model cache | Downloads a large model to node disks before the service starts. | CRDs `LocalModelCache` (cluster), `LocalModelNamespaceCache`, `LocalModelNodeGroup`, `LocalModelNode`. The controller makes download Jobs and PV/PVC pairs. A service with the same `storageUri` mounts the cache. Disabled by default. | preview | `kserve: pkg/apis/serving/v1alpha1/local_model_cache_types.go`, `ksite: .../modelcache/localmodel.md` |
| K4-37 | Kernel cache | Uses again the GPU kernel caches that vLLM compiles at start. | CRDs `KernelCache`, `KernelCacheCapture`, `KernelCacheNodeGroup`, `KernelCacheNode`. A capture sidecar pushes an immutable OCI artifact. The webhook mounts it as an OCI image volume on compatible pods. Master only (not in v0.21.0). | preview | `kserve: pkg/apis/serving/v1alpha1/kernel_cache_types.go`, `ksite: .../modelcache/kernel-cache/overview.md` |
| K4-38 | LLMInferenceService | Declares an LLM endpoint with a router and a scheduler. | CRD `serving.kserve.io` v1alpha1 and v1alpha2 (storage version v1alpha2). `spec`: `model{uri,name,lora}`, `runtime`, `replicas`, `scaling`, `parallelism`, `template`, `worker`, `prefill`, `router{gateway,route,ingress,scheduler}`, `kvCacheOffloading`, `rolloutStrategy`, `tracing`, `baseRefs`. | preview | `kserve: pkg/apis/serving/v1alpha2/llm_inference_service_types.go` |
| K4-39 | LLMInferenceServiceConfig | Shares defaults and composes configurations. | Same spec type. A service lists `baseRefs`; the controller merges them. Status `referencedBy`. | preview | same file; `ksite: .../llmisvc/llmisvc-config-composition.md` |
| K4-40 | Inference-aware routing | Routes each request by load and by prefix (KV) cache state. | HTTPRoute, then `InferencePool` (Gateway API Inference Extension), then an endpoint picker Deployment (`router.scheduler`). | preview | `ksite: .../llmisvc/llmisvc-overview.md`, `concepts/architecture/control-plane-llmisvc.md` |
| K4-41 | Prefill and decode separation | Runs prefill and decode in different pools. | `spec.prefill` is a second `WorkloadSpec`; the scheduler routes between the pools. | preview | `kserve: pkg/apis/serving/v1alpha2/llm_inference_service_types.go` |
| K4-42 | Multi-node and multi-GPU inference | Serves a model that is larger than one node. | LLMInferenceService: `worker` gives a LeaderWorkerSet; `parallelism{tensor,pipeline,data,dataLocal,expert}`. InferenceService: `workerSpec{pipelineParallelSize,tensorParallelSize}` with the multinode Hugging Face runtime (Ray). | preview | `kserve: pkg/apis/serving/v1beta1/predictor.go`, `component.go` |
| K4-43 | LoRA adapters | Serves many adapters on one base model. | `model.lora{adapters[], maxRank, maxAdapters, maxCpuAdapters}`. | preview | `kserve: pkg/apis/serving/v1alpha2/llm_inference_service_types.go` |
| K4-44 | KV cache offload | Moves the KV cache to CPU memory or disk. | `kvCacheOffloading{cpu, evictionPolicy, secondary[fileSystem{emptyDir or pvc}]}`. | preview | same file |
| K4-45 | LLM autoscale (WVA, KEDA) | Scales on saturation, queue depth and KV cache use. | `scaling{minReplicas, maxReplicas, wva{variantCost, hpa or keda}}` or `scaling.keda{triggers}`. WVA computes the replica count from Prometheus metrics; HPA or KEDA applies it. | preview | `ksite: .../llmisvc/autoscaling/llmisvc-autoscaling.md` |
| K4-46 | LLM canary by route group | Splits traffic between LLM services. | `router.route.group` and `weight`; status `router.group.members[{name, weight, stopped}]`. | preview | `kserve: pkg/apis/serving/v1alpha2/llm_inference_service_types.go` |
| K4-47 | AI gateway integration | Applies API keys and token rate limits. | Envoy AI Gateway resources (`AIGatewayRoute`, `AIServiceBackend`, `BackendSecurityPolicy`) count input, output and total tokens. External component. | preview | `ksite: .../ai-gateway/envoy-ai-gateway.md` |
| K4-48 | Hugging Face runtime | Serves a Hugging Face model by its id. | `huggingfaceserver` with backends `auto`, `huggingface`, `vllm`. Tasks: text generation, text-to-text, embeddings, fill-mask, token and sequence classification, question answering, time-series forecast. | beta | `kserve: python/huggingfaceserver/huggingfaceserver/task.py`, `__init__.py` |
| K4-49 | Ingress and URLs | Gets a stable URL for each service. | Knative mode: Istio VirtualService. Standard mode: Ingress or HTTPRoute (`enableGatewayApi`). Host from `domainTemplate` `{{ .Name }}-{{ .Namespace }}.{{ .IngressDomain }}`. | GA | `kserve: config/configmap/inferenceservice.yaml` (`ingress`) |
| K4-50 | Authentication and authorization | Protects an endpoint. | KServe has no built-in authentication. The docs use Istio `PeerAuthentication` (mTLS) and `AuthorizationPolicy`, or gateway policies. | unknown | `ksite: admin-guide/serverless/servicemesh/index.md` |
| K4-51 | Metrics | Scrapes request and latency metrics. | The Python server has `/metrics` (Prometheus). `metricsAggregator` merges queue-proxy and server metrics in Knative mode. Grafana dashboards are in the docs. | beta | `kserve: python/kserve/kserve/protocol/rest/server.py`, `qpext/` |
| K4-52 | Distributed tracing | Traces a request through the components. | `spec.tracing{exporterEndpoint, sampler, samplerArg, exporter}`; default endpoint `http://otel-collector:4317`. | preview | `kserve: pkg/apis/serving/v1beta1/tracing.go` |
| K4-53 | GPU and scheduling controls | Selects nodes, GPUs and schedulers. | PodSpec fields, `resourceClaims` (Dynamic Resource Allocation), `schedulerName`, annotation `serving.kserve.io/gpu-resource-types`. | beta | `kserve: pkg/apis/serving/v1alpha1/servingruntime_types.go` |
| K4-54 | Python control-plane and inference clients | Manages and calls services from Python. | `KServeClient`: `create`, `get`, `patch`, `replace`, `delete`, `wait_isvc_ready`, `set_credentials`, and functions for TrainedModel, InferenceGraph and local model caches. `InferenceRESTClient` and `InferenceGRPCClient`. | GA | `kserve: python/kserve/kserve/api/kserve_client.py`, `inference_client.py` |
| K4-55 | Models web app | Lists, creates (YAML), deletes and inspects services; shows logs. | The frontend polls the backend. The backend forces `metadata.namespace`. The metrics tab embeds Grafana in iframes. | beta | `kfdocs: ecosystem/kserve/webapp.md` |
| K4-56 | Status model | Reads readiness and the failure reason. | Conditions: `PredictorReady`, `TransformerReady`, `ExplainerReady`, `IngressReady`, `RoutesReady`, `LatestDeploymentReady`, `CanaryPredictorReady`, `Stopped`. `modelStatus` states: `Pending`, `Standby`, `Loading`, `Loaded`, `FailedToLoad`. | beta | `kserve: pkg/apis/serving/v1beta1/inference_service_status.go` |
| K4-57 | kfserving-lts repository | Nothing new. | Archived copy of KFServing 0.6.x (default branch `release-0.6`, tags to v0.6.1, last commit 2021-10-08). It needs Knative 0.19 and Istio 1.9. | deprecated | `gh api repos/kubeflow/kfserving-lts`, its `README.md` |
| K4-58 | RegisteredModel | Registers a logical model. | Fields: `id`, `name` (required), `description`, `externalId`, `owner`, `state` (`LIVE`, `ARCHIVED`), `customProperties`, `readme`, `maturity`, `language[]`, `tasks[]`, `provider`, `logo`, `license`, `licenseLink`, `libraryName`, `createTimeSinceEpoch`, `lastUpdateTimeSinceEpoch`. Stored as an MLMD Context. | preview | `hub: pkg/openapi/model_registered_model.go`, `docs/logical_model.md` |
| K4-59 | ModelVersion | Adds a version to a model. | Fields: `id`, `name`, `registeredModelId` (required), `author`, `state` (`LIVE`, `ARCHIVED`), `description`, `externalId`, `customProperties`, timestamps. Stored as an MLMD Context with a parent. | preview | `hub: pkg/openapi/model_model_version.go` |
| K4-60 | ModelArtifact | Records where the model file is and its format. | Fields: `uri`, `modelFormatName`, `modelFormatVersion`, `storageKey`, `storagePath`, `serviceAccountName`, `modelSourceKind`, `modelSourceClass`, `modelSourceGroup`, `modelSourceId`, `modelSourceName`, `state`, `artifactType: model-artifact`, `experimentId`, `experimentRunId`. | preview | `hub: pkg/openapi/model_model_artifact.go` |
| K4-61 | Document and dataset artifacts | Attaches documents and datasets to a version. | `DocArtifact{uri}`; `DataSet{uri, digest, sourceType, source, schema, profile}`. Artifact states: `UNKNOWN`, `PENDING`, `LIVE`, `MARKED_FOR_DELETION`, `DELETED`, `ABANDONED`, `REFERENCE`. | preview | `hub: pkg/openapi/model_data_set.go`, `model_doc_artifact.go` |
| K4-62 | Typed custom properties | Adds metadata keys to each entity. | `customProperties` is a map of name to a typed value: `MetadataStringValue`, `MetadataIntValue`, `MetadataDoubleValue`, `MetadataBoolValue`, `MetadataStructValue`, `MetadataProtoValue`. | preview | `hub: api/openapi/model-registry.yaml` |
| K4-63 | Serving records | Records where a version is deployed. | `ServingEnvironment{name}`; `InferenceService{registeredModelId, servingEnvironmentId, modelVersionId, runtime, desiredState: DEPLOYED or UNDEPLOYED}`; `ServeModel{modelVersionId, lastKnownState}` with states `UNKNOWN`, `NEW`, `RUNNING`, `COMPLETE`, `FAILED`, `CACHED`, `CANCELED`. | preview | `hub: pkg/openapi/model_inference_service.go`, `model_serve_model.go` |
| K4-64 | Experiment tracking | Records experiments, runs, metrics and parameters. | `Experiment{name, owner, state}`; `ExperimentRun{experimentId, status, startTimeSinceEpoch, endTimeSinceEpoch}` with status `RUNNING`, `SCHEDULED`, `FINISHED`, `FAILED`, `KILLED`; `Metric{value, timestamp, step}`; `Parameter{value, parameterType}`; metric history endpoints. Only in v1alpha3. KEP-0004 removes it from v1. | deprecated | `hub: api/openapi/model-registry.yaml`, `proposals/KEP-0004-api-v1-graduation/README.md` |
| K4-65 | Registry REST API v1alpha3 | Creates, reads, updates and finds entities. | Base `/api/model_registry/v1alpha3`. Collections: `registered_models`, `model_versions`, `model_artifacts`, `artifacts`, `serving_environments`, `inference_services`, `experiments`, `experiment_runs`. Verbs: GET list, POST, GET by id, PATCH. Singular paths find one entity by `name`, `externalId`, `parentResourceId`. No DELETE operation exists. | preview | `hub: api/openapi/model-registry.yaml` |
| K4-66 | Registry REST API v1 | Uses the cleaned API. | Base `/api/model_registry/v1`. Same entities without experiments. Path parameters in snake_case. `orderBy` on a bad field gives 400. v1alpha3 can send sunset headers (`--alpha-sunset-date`, RFC 8594). | preview | `hub: api/openapi/model-registry-v1.yaml`, `cmd/proxy.go` |
| K4-67 | Filter, order and pages | Lists entities with a filter. | `filterQuery` is a SQL-like string. `pageSize`, `nextPageToken`, `orderBy` (`CREATE_TIME`, `LAST_UPDATE_TIME`, `ID`), `sortOrder` (`ASC`, `DESC`). See section 5.8. | preview | `hub: api/openapi/model-registry.yaml`, `internal/db/filter/` |
| K4-68 | Registry storage backend | Operates one SQL database. | MySQL or PostgreSQL with the MLMD tables (see 2.2). 52 MySQL and 54 PostgreSQL migration files. | preview | `hub: internal/platform/db/` |
| K4-69 | Python client | Registers and reads models from a notebook. | `ModelRegistry(server_address, port, author, is_secure)`. Functions: `register_model`, `register_hf_model`, `upload_artifact_and_register_model`, `update`, `get_registered_model`, `get_model_version`, `get_model_artifact`, `get_registered_models`, `get_model_versions`. | preview | `hub: clients/python/src/model_registry/_client.py` |
| K4-70 | Model and image signing | Signs and verifies model artifacts. | Module `model_registry.signing`: `ModelSigner`, `ImageSigner`, `TrustManager`, `SigningConfig`. | preview | `hub: clients/python/src/model_registry/signing/` |
| K4-71 | Deploy by registry reference | Uses `storageUri: model-registry://{modelName}/{modelVersion}`. | A `ClusterStorageContainer` runs `mr-storage-initializer`. It parses the URI, reads the artifact URI from the registry, and downloads with the KServe storage package. | preview | `hub: cmd/csi/README.md`, `kfdocs: components/hub/getting-started.md` |
| K4-72 | Deployment sync controller | Sees in the registry which versions are deployed. | The controller watches KServe `InferenceService` objects with labels `modelregistry/registered-model-id` and `modelregistry/model-version-id`, and writes records through the REST API. It uses a finalizer. | preview | `hub: pkg/inferenceservice-controller/controller.go` |
| K4-73 | Async upload job | Copies a model between stores and registers it. | A Python Job. Sources and destinations: S3, OCI, URI, PVC. Configuration order: arguments, environment variables, credential files, defaults. | preview | `hub: jobs/async-upload/README.md` |
| K4-74 | Model catalog | Finds approved models from many sources in one list. | Read-only API `/api/model_catalog/v1alpha1` (and `/v1`): `sources`, `sources/preview`, `models`, `models/filter_options`, `labels`, `sources/{id}/models/{name+}`, `.../artifacts`. Source types `yaml` and `hf`. Include and exclude globs, named queries, labels. | preview | `hub: api/openapi/catalog.yaml`, `docs/catalog-yaml-reference.md` |
| K4-75 | Catalog performance data | Compares models by benchmark numbers. | Metrics artifacts for each model; endpoint `.../artifacts/performance`; filters such as `ttft_p90 < 100` in named queries. | preview | `hub: api/openapi/catalog.yaml`, `docs/catalog-yaml-reference.md` |
| K4-76 | MCP server catalog | Lists approved MCP servers and their tools. | API `/api/mcp_catalog/v1alpha1/mcp_servers`, `/filter_options`, `/{server_id}`, `/tools`, `/tools/{tool_name}`. Fields for security indicators, endpoints (remote) and artifacts (local). | preview | `hub: api/openapi/catalog.yaml` |
| K4-77 | Agent and skill catalogs | Lists agents and skill bundles. | `/api/agent_catalog/v1alpha1/agents` and `/api/skill_catalog/v1/skills` (skills only in the v1 spec; KEP-0005). | preview | `hub: api/openapi/catalog-v1.yaml`, `proposals/KEP-0005-skills-catalog/` |
| K4-78 | Catalog plugin framework | Adds a new asset type. | A generator (`catalog-gen`) makes the plugin skeleton, then the developer adds entity services, OpenAPI code, a DB provider, a loader and routes. | preview | `hub: docs/writing-a-catalog-plugin.md`, `catalog/internal/plugin` |
| K4-79 | Hub UI | Registers, lists, edits and archives models; browses catalogs. | Pages: `modelRegistry`, `modelRegistrySettings`, `modelCatalog`, `modelCatalogSettings`, `mcpCatalog`, `mcpCatalogSettings`, `agentsCatalog`, `settings`. | preview | `hub: clients/ui/frontend/src/app/pages` |
| K4-80 | UI backend and access control | Signs in through Kubeflow and selects a namespace. | The BFF reads the header `kubeflow-userid` or a bearer token and checks Kubernetes access. It proxies to the registry service of a namespace. | preview | `hub: clients/ui/bff/README.md` |
| K4-81 | Install and tenancy | Installs one registry for each profile namespace. | Kustomize overlays: `overlays/db` (MySQL), `overlays/postgres`, options `istio`, `ui`, `csi`, `controller`, `catalog`. The catalog is for the cluster; the registry is for a tenant. | preview | `hub: manifests/kustomize`, `kfdocs: components/hub/installation.md` |
| K4-82 | MCP server core | Connects an agent to Kubeflow. | FastMCP server. `kubeflow-mcp serve --clients trainer,spark,pipelines,optimizer --persona ... --mode ... --transport stdio or http`. Client modules load as plugins. | preview | `mcp: kubeflow_mcp/cli.py`, `core/server.py`, `README.md` |
| K4-83 | Trainer tools (23) | Plans, submits and monitors training jobs. | `pre_flight`, `check_compatibility`, `get_cluster_resources`, `estimate_resources`, `list_training_jobs`, `get_training_job`, `list_runtimes`, `get_runtime`, `fine_tune`, `run_custom_training`, `run_container_training`, `get_training_logs`, `get_training_events`, `wait_for_training`, `update_training_job`, `delete_training_job`, `inspect_crd`, `inspect_controller`, `create_runtime`, `patch_runtime`, `delete_runtime`, `health_check`, `get_server_logs`. They wrap `TrainerClient`. | preview | `mcp: kubeflow_mcp/trainer/__init__.py` |
| K4-84 | Pipelines tools (14) | Registers pipelines and starts runs. | `list_pipelines`, `get_pipeline`, `list_experiments`, `get_experiment`, `create_pipeline`, `delete_pipeline`, `list_pipeline_runs`, `get_pipeline_run`, `get_pipeline_logs`, `create_pipeline_run`, `stop_pipeline_run`, `retry_pipeline_run`, `create_experiment`, `delete_experiment`. They wrap `kubeflow.pipelines.PipelinesClient`. On main only. | preview | `mcp: kubeflow_mcp/pipelines/__init__.py` |
| K4-85 | Spark tools (5) | Makes and deletes Spark Connect sessions. | `list_spark_sessions`, `get_spark_session`, `get_spark_session_logs`, `create_spark_session`, `delete_spark_session`. They wrap `kubeflow.spark.SparkClient`. On main only. | preview | `mcp: kubeflow_mcp/spark/__init__.py` |
| K4-86 | Optimizer tools (17) | Runs hyperparameter experiments with Katib. | `katib_pre_flight`, `list_hpo_experiments`, `get_hpo_experiment`, `get_hpo_experiment_status`, `get_trial`, `get_successful_trials`, `list_suggestions`, `create_hpo_experiment`, `create_hpo_experiment_from_spec`, `get_hpo_experiment_trials`, `get_best_trial`, `get_suggestion`, `get_hpo_experiment_trial_logs`, `get_hpo_experiment_events`, `wait_for_hpo_experiment`, `update_hpo_experiment`, `delete_hpo_experiment`. The hub client is a stub with 7 planned tools. | preview | `mcp: kubeflow_mcp/optimizer/__init__.py`, `hub/__init__.py` |
| K4-87 | Personas and policy file | Limits which tools an agent sees. | Personas `readonly` (default), `data-scientist`, `ml-engineer`, `platform-admin`; each includes the lower ones. The policy file adds deny rules, namespaces and custom personas. A policy file that does not load stops the server. | preview | `mcp: kubeflow_mcp/core/policy.py`, `ARCHITECTURE.md` |
| K4-88 | Preview before change | Sees the planned change before it is applied. | Each mutating tool returns a preview unless the call has `confirmed=True`. | preview | `mcp: README.md`, `kubeflow_mcp/trainer/api/training.py` |
| K4-89 | Tool modes | Decreases the token cost of the tool list. | `full`; `progressive` (3 meta-tools: `list_tools`, `describe_tools`, `execute_tool`); `semantic` (2 meta-tools: `find_tools`, `execute_tool`, with embedding or keyword search). | preview | `mcp: kubeflow_mcp/core/dynamic_tools.py` |
| K4-90 | MCP resources | Gives guides to the agent. | Resource URIs: `trainer://guides/{training-patterns,platform-fixes,troubleshooting}`, `pipelines://guides/{workflow-patterns,authoring,troubleshooting}`, `spark://guides/{session-patterns,troubleshooting}`, `optimizer://guides/{hpo-patterns,troubleshooting}`. No MCP prompts. | preview | `mcp: kubeflow_mcp/*/__init__.py`, `core/resources.py` |
| K4-91 | HTTP authentication | Protects the HTTP transport. | A static bearer token (`--auth-token`) or JWT with JWKS, issuer and audience. Host and Origin checks against DNS rebinding. The caller identity is not mapped to a Kubernetes identity. | preview | `mcp: kubeflow_mcp/core/auth.py`, `ARCHITECTURE.md` |
| K4-92 | Audit, traces, resilience | Operates the server. | Each tool call is logged with masked parameters, duration and correlation id. Optional OpenTelemetry spans. Rate limiter and circuit breaker. | preview | `mcp: kubeflow_mcp/core/resilience.py`, `ARCHITECTURE.md` |
| K4-93 | SemanticModel resource | Defines datasets, relationships and metrics one time. | CRD `semantic.ossie.io/v1alpha1` (short name `sm`). `spec`: `connection{catalog, database, viewDatabase}`, `ossie{name, datasets[], relationships[], metrics[], ai_context}`, `governance`, `views[]`, `joins[]`, `metricConstraints[]`. Expressions have a dialect: `ANSI_SQL`, `SNOWFLAKE`, `MDX`, `TABLEAU`, `DATABRICKS`, `MAQL`, `STARROCKS`. | preview | `sem: api/v1alpha1/semanticmodel_types.go` |
| K4-94 | Deterministic SQL planner | Asks for metrics by name and gets one SQL statement. | The planner resolves names, finds the smallest join tree, expands metric expressions, protects ratio metrics from join fan-out with primary keys, adds filters, time grain, order and limit, and renders through a dialect emitter. No LLM writes SQL. | preview | `sem: internal/planner/plan.go`, `plan_sql.go`, `website/.../architecture/agent-to-sql.md` |
| K4-95 | Governance | Limits metrics, fields and rows for each role. | `governance.roles[{name, allowMetrics (globs), denyFields, rowFilters[{dataset, predicate}]}]`, `defaultRole`, optional `external.providerRef` (OPA or Ranger, fail-closed). The role policy is compiled into the SQL. | preview | `sem: api/v1alpha1/semanticmodel_types.go`, `internal/governance/` |
| K4-96 | Governed views | Gives BI tools the same metric as SQL views. | `views[{name, metrics, dimensions, filters, timeGrain, role}]`. The operator compiles each view with the same planner and creates it in the engine. A finalizer drops views. | preview | `sem: controllers/semanticmodel_controller.go` |
| K4-97 | Validate, drift check, publish | Applies a model safely. | Conditions `Validated`, `Compiled`, `Published`, `DriftDetected`, `ViewsReady`. `status.modelVersion` is a content hash. The compiled model is `compiled-model.json` in a ConfigMap. | preview | `sem: api/v1alpha1/semanticmodel_types.go`, `website/.../architecture.mdx` |
| K4-98 | Semantic REST API and MCP tools | Queries from apps and agents. | REST: `GET /v1/models`, `GET /v1/models/{model}/metrics`, `GET /v1/models/{model}/dimensions`, `POST /v1/models/{model}/query`, `POST /v1/models/{model}/sql`. MCP tools: `list_models`, `list_metrics`, `list_dimensions`, `query_metric`. | preview | `sem: internal/serving/rest/rest.go`, `internal/serving/mcp/mcp.go` |
| K4-99 | ossiectl | Makes and checks models on a workstation. | Commands `validate`, `derive` (from Glue, the engine or DataHub), `unwrap`, `wrap` (Ossie document to and from the Kubernetes resource). | preview | `sem: cmd/ossiectl/main.go` |
| K4-100 | Engines and catalog sources | Uses an existing warehouse. | Engine adapter = dialect emitter + client. Trino and StarRocks ship. Catalog sources: Glue, `information_schema`, DataHub. | preview | `sem: internal/emitter/`, `internal/catalog/` |
| K4-101 | SparkApplication resource | Declares one Spark batch job. | CRD `sparkoperator.k8s.io/v1beta2`. `spec`: `type` (`Java`, `Scala`, `Python`, `R`), `mode` (`cluster`, `client`, `in-cluster-client`), `sparkVersion`, `image`, `mainClass`, `mainApplicationFile`, `arguments`, `sparkConf`, `hadoopConf`, `deps{jars, files, pyFiles, packages, repositories, archives}`, `driver`, `executor`, `volumes`, `restartPolicy`, `monitoring`, `dynamicAllocation`, `batchScheduler`, `timeToLiveSeconds`, `suspend`. | beta | `spark: api/v1beta2/sparkapplication_types.go` |
| K4-102 | Submission and state tracking | Applies the resource and reads the state. | The controller builds `spark-submit` arguments and runs the command in the controller pod. A pod monitor maps driver and executor pod states to `status.appState`: `SUBMITTED`, `RUNNING`, `COMPLETED`, `FAILED`, `SUBMISSION_FAILED`, `PENDING_RERUN`, `INVALIDATING`, `SUCCEEDING`, `FAILING`, `SUSPENDING`, `SUSPENDED`, `RESUMING`, `UNKNOWN`. | beta | `spark: docs/website/overview/index.md`, `api/v1beta2/sparkapplication_types.go` |
| K4-103 | Restart policy and retries | Restarts a failed job. | `restartPolicy{type: Never, OnFailure, Always; onFailureRetries; onFailureRetryInterval; onSubmissionFailureRetries; onSubmissionFailureRetryInterval}`. Linear back-off. A restart is a new submission. | beta | same files |
| K4-104 | ScheduledSparkApplication | Runs a job on a cron schedule. | `spec`: `schedule`, `timeZone`, `template` (a SparkApplicationSpec), `suspend`, `concurrencyPolicy` (`Allow`, `Forbid`, `Replace`), `successfulRunHistoryLimit`, `failedRunHistoryLimit`. Status has `lastRun`, `nextRun`, past run names. | beta | `spark: api/v1beta2/scheduledsparkapplication_types.go` |
| K4-105 | SparkConnect resource | Starts a long-running Spark Connect server for interactive clients. | CRD `sparkoperator.k8s.io/v1alpha1`. `spec`: `sparkVersion`, `image`, `sparkConf`, `hadoopConf`, `server` (pod spec, optional Service), `executor{instances}`, `dynamicAllocation`. The operator makes the server pod, a Service and a ConfigMap with the executor pod template. States: `Provisioning`, `Ready`, `NotReady`, `Failed`. | preview | `spark: api/v1alpha1/sparkconnect_types.go`, `docs/website/user-guide/spark-connect.md` |
| K4-106 | Pod customization | Adds volumes, ConfigMaps, affinity, sidecars to Spark pods. | The mutating webhook changes driver and executor pods, or the user gives a full pod `template`. Fields: `configMaps`, `secrets`, `env`, `volumeMounts`, `affinity`, `tolerations`, `sidecars`, `initContainers`, `gpu{name, quantity}`, `securityContext`. | beta | `spark: api/v1beta2/sparkapplication_types.go` (`SparkPodSpec`) |
| K4-107 | Dynamic allocation | Lets Spark add and remove executors. | `dynamicAllocation{enabled, initialExecutors, minExecutors, maxExecutors, shuffleTrackingEnabled, shuffleTrackingTimeout}`. | beta | same file |
| K4-108 | Batch schedulers | Uses gang scheduling and queues. | `batchScheduler` and `batchSchedulerOptions{queue, priorityClassName, resources}`. Plugins: `volcano`, `yunikorn`, `kubescheduler`. | beta | `spark: internal/scheduler/` |
| K4-109 | Monitoring | Exports Spark metrics to Prometheus. | `monitoring{exposeDriverMetrics, exposeExecutorMetrics, metricsProperties, prometheus{jmxExporterJar, port, configFile}}`. The operator also has its own metrics. | beta | `spark: api/v1beta2/sparkapplication_types.go`, `internal/metrics` |
| K4-110 | Spark UI exposure | Opens the Spark UI of a running job. | The operator makes a Service and an optional Ingress (`sparkUIOptions`, `driverIngressOptions`). Status `driverInfo{webUIAddress, webUIIngressAddress}`. | beta | same file |
| K4-111 | Resource quota check | Refuses a job that does not fit the namespace quota. | A validating webhook counts the resources of active applications and pods (`-enable-resource-quota-enforcement=true`). | beta | `spark: docs/website/user-guide/resource-quota-enforcement.md` |
| K4-112 | Suspend, resume, TTL | Stops a job for a time; deletes old jobs. | `spec.suspend`, `spec.timeToLiveSeconds`, `spec.managedBy`. | beta | `spark: api/v1beta2/sparkapplication_types.go` |
| K4-113 | REST submitter | Submits faster in bursts. | The operator sends each submission to a separate service that creates the driver pod through the Kubernetes API. Feature gate `RestSubmitter` (alpha). | preview | `spark: docs/website/user-guide/rest-submitter.md` |
| K4-114 | Notebook integration | Gets a `SparkSession` from a notebook with a few lines of Python. | `SparkClient().connect()` in the Kubeflow SDK makes a `SparkConnect` resource in the namespace of the user and returns a connected session. | preview | `spark: docs/website/user-guide/notebooks-spark-operator.md` |
| K4-115 | Operator scale-out | Runs many operator instances or replicas. | Documentation pages for leader election and for many instances of the operator. | beta | `spark: docs/website/user-guide/leader-election.md`, `running-multiple-instances-of-the-operator.md` |
| K4-116 | Feast entity | Names the join key of features. | `EntitySpecV2{name, project, value_type, description, join_key, tags, owner}`. | GA | `feast: protos/feast/core/Entity.proto` |
| K4-117 | Feast feature view | Declares a group of features from one source. | `FeatureViewSpec{name, project, entities[], features[], ttl, batch_source, stream_source, online, offline, mode, feature_transformation, version, disabled, online_config}`. Meta: `materialization_intervals[]`, `state` (`CREATED`, `GENERATED`, `MATERIALIZING`, `AVAILABLE_ONLINE`). | GA | `feast: protos/feast/core/FeatureView.proto` |
| K4-118 | On-demand and stream feature views | Computes features at request time or from a stream. | Protos `OnDemandFeatureView.proto` and `StreamFeatureView.proto`. Request data sources are experimental; stream sources are alpha. | preview | `feast: protos/feast/core/`, `docs/getting-started/concepts/data-ingestion.md` |
| K4-119 | Feast feature service | Names the feature set of one model. | `FeatureService.proto`; a request can give `feature_service` in place of a feature list. | GA | `feast: protos/feast/core/FeatureService.proto`, `protos/feast/serving/ServingService.proto` |
| K4-120 | Feast registry and apply | Publishes feature definitions from a repository. | `feast apply` writes the definitions to the registry (a protobuf file in an object store, or SQL) and updates infrastructure. Permissions and projects are registry objects. | GA | `feast: docs/getting-started/components/overview.md`, `protos/feast/core/Registry.proto` |
| K4-121 | Offline store and point-in-time join | Builds a training set that is correct for each event time. | `store.get_historical_features(entity_df, features)`. Feast runs a query in the offline store (files, BigQuery, Snowflake, Redshift, Spark, Trino, DuckDB, Postgres and more). See section 5.13. | GA | `feast: docs/getting-started/concepts/point-in-time-joins.md` |
| K4-122 | Online store and online retrieval | Reads the latest features with low latency. | `GetOnlineFeatures(features or feature_service, entities, full_feature_names)` returns feature vectors with `values`, `statuses`, `event_timestamps`. Stores: Redis, DynamoDB, Postgres, SQLite, Cassandra, Bigtable, Milvus and more. | GA | `feast: protos/feast/serving/ServingService.proto` |
| K4-123 | Materialization | Loads feature values from the offline store to the online store. | `feast materialize <start> <end>` or `materialize-incremental <end>`. A compute engine does the work (local by default; Spark, Ray, Flink, Lambda, Snowflake options). A scheduler must call it. | GA | `feast: docs/getting-started/concepts/data-ingestion.md` |
| K4-124 | Push and stream ingestion | Writes fresh features from a stream job. | Push sources write to the online store, the offline store or the two. Kafka and Kinesis sources are metadata only: "The onus is on the user to ingest". | beta | same file |
| K4-125 | Feast feature server | Serves features on REST and gRPC. | A horizontally scalable server for online reads; an authorization manager checks tokens against permission policies. | GA | `feast: docs/getting-started/components/overview.md` |
| K4-126 | Vector search | Uses the online store for retrieval-augmented generation. | Document embeddings go into a vector online store (for example Milvus). The Kubeflow GenAI page uses this for RAG. | unknown | `kfdocs: genai/use-cases.md` |
| K4-127 | Feast in Kubeflow | Uses features in pipelines and at serving. | Documentation only: install Feast in the same cluster; call `get_historical_features` in a pipeline step; call the online store from a KServe transformer. Kubeflow has no Feast code. | unknown | `kfdocs: ecosystem/feast/introduction.md`, `ksite: .../transformers/feast-feature-store/feast-feature-store.md` |
| K4-128 | OGX | Runs an OpenAI-compatible agent API server. | `ogx-ai/ogx` (new name of Llama Stack, MIT, v1.4.2). Endpoints: `/v1/chat/completions`, `/v1/completions`, `/v1/embeddings`, Responses API, `/v1/vector_stores`, `/v1/files`, `/v1/batches`, `/v1alpha/skills`, `/v1/messages` (Anthropic SDK), `/v1alpha/interactions`. Kubeflow integration = RAG ingestion pipelines in `opendatahub-io/rag`. | unknown | `kfdocs: ecosystem/ogx/introduction.md`, `gh api repos/ogx-ai/ogx/readme` |
| K4-129 | Examples repository | Reads old end-to-end examples. | About 40 directories. See section 4.8. The README says the repository is not maintained. | deprecated | `kubeflow/examples: README.md` |

## 4. User-facing surface

### 4.1 KServe resources (API group `serving.kserve.io`)

- v1beta1: `InferenceService`.
- v1alpha1: `ServingRuntime`, `ClusterServingRuntime`, `TrainedModel`, `InferenceGraph`, `ClusterStorageContainer`, `LocalModelCache`, `LocalModelNamespaceCache`, `LocalModelNodeGroup`, `LocalModelNode`, `LLMInferenceService`, `LLMInferenceServiceConfig`; on master also `KernelCache`, `KernelCacheCapture`, `KernelCacheNodeGroup`, `KernelCacheNode`.
- v1alpha2: `LLMInferenceService`, `LLMInferenceServiceConfig` (storage version).
- Annotations: `serving.kserve.io/deploymentMode` (`Knative`, `Standard`, `ModelMesh`; old `Serverless`, `RawDeployment`), `serving.kserve.io/autoscalerClass` (`hpa`, `kpa`, `keda`, `external`, `none`), `serving.kserve.io/stop`, `serving.kserve.io/storageSecretName`, `serving.kserve.io/gpu-resource-types`.
- Component fields common to predictor, transformer and explainer (`ComponentExtensionSpec`): `minReplicas`, `maxReplicas`, `scaleTarget`, `scaleMetric`, `scaleMetricType`, `autoScaling`, `containerConcurrency`, `timeout`, `canaryTrafficPercent`, `logger`, `batcher`, `labels`, `annotations`, `deploymentStrategy`.

### 4.2 KServe data plane

- V1: `GET /v1/models`, `GET /v1/models/{m}`, `POST /v1/models/{m}:predict`, `POST /v1/models/{m}:explain`.
- V2 REST: `GET /v2`, `/v2/health/live`, `/v2/health/ready`, `/v2/models`, `/v2/models/{m}[/versions/{v}]`, `.../ready`; `POST .../infer`; `POST /v2/repository/models/{m}/load`, `/unload`.
- V2 gRPC: `GRPCInferenceService` (8 RPCs, see K4-18).
- OpenAI: `POST /openai/v1/completions`, `/openai/v1/chat/completions`, `/openai/v1/embeddings`, `/openai/v1/rerank`; `GET /openai/v1/models`.
- Time series: `POST /v1/timeseries/forecast`, `GET /v1/timeseries/models`.
- Other: `GET /` (liveness), `GET /metrics`.
- Protocol names in specs: `v1`, `v2`, `grpc-v1`, `grpc-v2`.

### 4.3 KServe SDK and UI

- Python `KServeClient`: `set_credentials`, `create`, `get`, `patch`, `replace`, `delete`, `is_isvc_ready`, `wait_isvc_ready`, `create_trained_model`, `delete_trained_model`, `wait_model_ready`, `create_inference_graph`, `delete_inference_graph`, `get_inference_graph`, `is_ig_ready`, `wait_ig_ready`, and create/get/delete/ready functions for `local_model_node_group`, `local_model_cache`, `local_model_namespace_cache`.
- Python runtime: `kserve.Model`, `kserve.ModelServer`, `InferenceRESTClient`, `InferenceGRPCClient`.
- No KServe CLI. Users apply YAML with `kubectl`.
- UI: the models web app (list, create from YAML, delete, details, logs, metrics tab).
- Samples: Kafka event pipeline, Feast transformer, image InferenceGraph pipeline.

### 4.4 Hub

- Registry REST v1alpha3 and v1: see K4-65 and K4-66. 56 operations in v1alpha3, for example `createRegisteredModel`, `getRegisteredModelVersions`, `createRegisteredModelVersion`, `upsertModelVersionArtifact`, `findModelVersion`, `createEnvironmentInferenceService`, `createInferenceServiceServe`, `getExperimentRunMetricHistory`.
- Catalog REST: model catalog (K4-74), MCP catalog (K4-76), agent and skill catalogs (K4-77).
- Python: `model_registry.ModelRegistry` (K4-69), `model_registry.signing`.
- UI pages: K4-79.
- No CLI. The docs call the Python client "CLI".
- Kubernetes: `ClusterStorageContainer` for `model-registry://`; labels `modelregistry/registered-model-id`, `modelregistry/model-version-id` on `InferenceService`.

### 4.5 MCP server

- CLI: `kubeflow-mcp serve` with `--clients`, `--persona`, `--mode`, `--instruction-tier`, `--transport`, `--auth-token`, `--otel-endpoint`, `--log-level`, `--log-format`, `--no-banner`.
- Environment: `KUBEFLOW_MCP_CLIENTS`, `KUBEFLOW_MCP_PERSONA`, `KUBEFLOW_MCP_AUTH_TOKEN`, `KUBEFLOW_MCP_JWKS_URI`, `KUBEFLOW_MCP_JWT_ISSUER`, `KUBEFLOW_MCP_JWT_AUDIENCE`, `KUBEFLOW_MCP_ALLOWED_HOSTS`, `KUBEFLOW_MCP_ALLOWED_ORIGINS`, `KUBEFLOW_MCP_PIPELINES_URL`, `KUBEFLOW_MCP_UNSAFE_SCRIPTS`.
- Tools: K4-83 to K4-86. Resources: K4-90.
- Package `kubeflow-mcp` (PyPI), image `ghcr.io/kubeflow/mcp-server`.

### 4.6 Semantic operator

- Resource `SemanticModel` (`sm`). REST and MCP: K4-98. CLI `ossiectl`: K4-99. Helm chart in `charts/`.

### 4.7 Spark operator

- Resources: `SparkApplication`, `ScheduledSparkApplication` (v1beta2), `SparkConnect` (v1alpha1).
- Install: Helm chart `charts/spark-operator-chart`, or Kustomize.
- Python API types: `api/python_api/kubeflow_spark_api`. Kubeflow SDK: `SparkClient`.
- No CLI in v2 (users apply YAML).

### 4.8 Examples repository (`kubeflow/examples`)

- End-to-end: Named Entity Recognition, GitHub issue summarization (and a Pachyderm variant), PyTorch MNIST, MNIST, Distributed Object Detection, Financial Time Series, Pipelines (simple notebook pipeline, MNIST pipelines).
- Component-focused: XGBoost Ames housing.
- Kaggle directories: titanic, house-prices, digit-recognition, bluebook-for-bulldozers, american-express-default, facial-keypoints-detection, G-research-crypto, h-and-m-fash-rec, jpx-tokyo-stock-exchange, disaster-tweets NLP, openvaccine, store-sales-forecasting, telco-customer-churn.
- Others: `kserve` (kubeflow-e2e-mnist notebook, first InferenceService with the SDK), `kfp-spark` (a pipeline that applies a `SparkApplication`), `code_search`, `tensorflow-horovod`, `FaceNet-distributed-training`, `prophet_bento_timeseries`, `xgboost_synthetic`, `demos` (yelp, simple pipeline, recurring).
- Several examples use removed components (TFJob operator, Seldon, JupyterHub, ksonnet).

### 4.9 Feast

- SDK: `FeatureStore.apply`, `get_historical_features`, `get_online_features`, `materialize`, `materialize_incremental`, `push`.
- CLI: `feast apply`, `feast materialize`, `feast materialize-incremental`.
- gRPC `ServingService`: `GetFeastServingInfo`, `GetOnlineFeatures`.

## 5. Semantics that a re-implementation must get right

### 5.1 Runtime selection (KServe)

Source: `kserve: pkg/apis/serving/v1beta1/predictor_model.go`.

- Exactly one predictor implementation: "The following fields follow a "1-of" semantic. Users must specify exactly one spec."
- A runtime is a candidate only if it is not disabled, its `multiModel` flag agrees with the mode, its protocol list contains the protocol of the model (or the list is empty), its multi-node flag agrees, and it supports the format.
- Format match uses labels `mt:<name>` and `mt:<name>:<version>`. "If runtime isn't explicitly set, only add labels for modelFormats where AutoSelect is true."
- The default protocol of a model is `v1` when `protocolVersion` is not set.
- Order: namespace runtimes come before cluster runtimes. In each list, higher `priority` comes first: "runtime with priority specified takes precedence". Equal priorities keep the first order, which is creation time (newest first), then name. The code uses a stable sort because "sort.Slice is unstable and would permute those ties, re-selecting a different runtime".
- `priority` "is not considered if AutoSelect is either false or not specified" (`servingruntime_types.go`).

### 5.2 Deployment modes and scale to zero (KServe)

- Mode names: `Knative` (old `Serverless`), `Standard` (old `RawDeployment`), `ModelMesh`. The old names are normalized (`pkg/constants/constants.go`, `ParseDeploymentMode`).
- `minReplicas`: "defaults to 1 but can be set to 0 to enable scale-to-zero" (`component.go`). Scale to zero works only in Knative mode: ""Scale down to zero" is not supported in `Standard` mode" (`ksite: .../hpa-autoscaler.md`).
- KPA: "The annotation `autoscaling.knative.dev/target` is a soft limit rather than a strictly enforced limit." `containerConcurrency` "sets the hard limit of the container concurrency".
- Autoscaler defaults in the ConfigMap section `autoscaler`: `scaleUpStabilizationWindowSeconds: 0`, `scaleDownStabilizationWindowSeconds: 300`.
- Default resources of a model container: CPU 1 and memory 2Gi for request and limit (ConfigMap `inferenceService`).

### 5.3 Canary and rollout (KServe)

- Knative canary: "KServe automatically tracks the last good revision that was rolled out with 100% traffic." "If there is an unhealthy or bad revision applied, traffic will not be routed to that bad revision." (`ksite: .../rollout-strategies/canary.md`).
- Standard canary list (`inference_service_validation.go`, `components/predictor.go`):
  - "canary is only supported in Standard deployment mode".
  - "The sum of all canary TrafficPercent values must be <= 100. Set to 0 for dark launch (deploy without routing traffic)."
  - A canary cannot set `maxReplicas`, `scaleTarget` or `scaleMetric`: "canary uses fixed replicas". A canary cannot set `workerSpec`.
  - Canary replicas = `ceil(stableReplicas * trafficPercent / 100)`, where `stableReplicas` is `predictor.minReplicas` or 1.
  - The stable `minReplicas` decreases by the replica count of the canaries that are ready, but not below 1. "Not-ready canaries are not counted, so the stable Deployment is not scaled down until canary pods can serve traffic."
  - The canary predictor is the stable predictor with the canary fields merged on top (`mergo.WithOverride`).
  - "To promote a canary without restart, set predictor.name to the canary name and remove the canary entry."
- Rolling update precedence in Standard mode (`ksite: .../rollout-strategy-standard.md`): "1. Multinode deployment override (HIGHEST priority) ... 2. User-defined DeploymentStrategy ... 3. ConfigMap rollout strategy ... 4. KServe default values". The KServe defaults are `maxUnavailable: 25%` and `maxSurge: 25%`. Multinode forces `maxUnavailable: 0%` and `maxSurge: 100%`.

### 5.4 Protocols (KServe)

- V1 payloads: predict request `{"instances": []}`, response `{"predictions": []}`; explain response `{"predictions": [], "explanations": []}`; model ready `{"name": <model_name>, "ready": $bool}`; list `{"models": [<model_name>]}`.
- Differences (`ksite: concepts/architecture/data-plane/data-plane.md`): "V2 does not currently support the explain endpoint", "V2 endpoint paths use `/` instead of `:`", "V2 renamed `:predict` endpoint to `/infer`", "V2 allows for model versions in the request path (optional)".
- Binary extension: "Binary data is organized in little-endian byte order, row major, without stride or padding between elements."
- gRPC tensor content: typed repeated fields in `InferTensorContents`, or `raw_input_contents`; "Protobuf oneof is not used because oneofs cannot contain repeated fields."

### 5.5 Request batcher (KServe)

Source: `kserve: pkg/batcher/handler.go`.

- The batcher appends the `instances` of each request to one list and remembers the index range of each caller.
- Trigger: `CurrentInputLen >= MaxBatchSize || (elapsed_ms >= MaxLatency && CurrentInputLen > 0)`. The loop polls each 100 microseconds.
- It sends one request `{"instances": [...]}` to the model. Each caller gets `{"message", "batchId", "predictions"}` with only its own predictions, in order.
- If the count of predictions is different from the count of instances, all callers get the message "size of prediction is not equal to the size of instances".
- If the model returns a status other than 200, all callers get the response body as `message`.
- Code defaults: `MaxBatchSize = 32`, `MaxLatency = 5000` (ms). The docs page says 500 ms. V1 HTTP only: "gRPC is not supported yet".

### 5.6 InferenceGraph router (KServe)

Source: `kserve: cmd/router/main.go`.

- `Splitter`: the router takes a random integer in [0, 100) and selects the first step where the cumulative weight is larger. The weights must sum to 100.
- `Switch`: the router selects the first step whose condition (a gjson path) exists in the input. No match gives 404 with "None of the routes matched with the switch condition".
- `Ensemble`: all steps run concurrently with the same input. The response is one JSON object; each key is the step name, or the index if the step has no name. "First failed hard dependency will decide the response and response code for ensemble node".
- `Sequence`: each step gets the original request, or the previous response when `data: $response`. `mapPredictionsToInstances` moves `predictions` to `instances`. If a step has a condition and the previous response does not match, the sequence stops and returns that response with 200. A `Hard` step with a status that is not 2xx stops the sequence and returns that status.
- A step target is one of `nodeName`, `serviceName`, `serviceUrl`. The root node has the name `root`.

### 5.7 Storage and cache (KServe)

- PVC URI: `pvc://<name>[/path]` (`pkg/utils/storage.go`).
- The `storage` spec (key in a secret) supports only `s3://`, `hdfs://`, `webhdfs://` (`SupportedStorageSpecURIPrefixList`).
- Multinode: "Multinode only supports 'pvc' and 'oci' Storage Protocol" and "Multinode only supports 'none' autoscaler".
- OCI: use a specific tag. With `latest` or no tag the pull policy is `Always` and the node cache does not help (`ksite: .../providers/oci.md`).
- Local model cache: the folder name is the first 16 hexadecimal characters of the SHA-256 of `sourceModelUri`: "all models with the same URI share the same folder". `sourceModelUri` is immutable. A `ClusterStorageContainer` with `workloadType: localModelDownloadJob` "takes precedence over inline credential fields".
- Payload log events: types `org.kubeflow.serving.inference.request` and `org.kubeflow.serving.inference.response`; extension attributes `inferenceservicename`, `namespace`, `component`, `endpoint`; the request id is the CloudEvents id.

### 5.8 Model Registry (Hub)

- Role: "The Model Registry is a passive repository for metadata and is not meant to be a Control Plane. It does not perform any active orchestration" (`kfdocs: components/hub/reference/architecture.md`).
- Names: a version name is unique in its registered model. The store adds a prefix: "To avoid name clash this is technically named with the prefix of the owned entity (Registered Model)." The same rule applies to an artifact in a version.
- `register_model()` "is a fluent way to do at-once _upsertion_ of RegisteredModel, ModelVersion along with the ModelArtifact" (`hub: docs/logical_model.md`).
- Ids are strings of integers. Times are strings of epoch milliseconds (`"createTimeSinceEpoch": "1707765353963"`).
- No hard delete in the REST API. Lifecycle uses `state` (`LIVE`, `ARCHIVED`) and the artifact states.
- `uri`, `storageKey`, `storagePath`: "We recommend using the URI protocol to identify the kind of storage". `storage_key` is the name of a credential, for example "the name of a Kubernetes Secret".
- `filterQuery` (`hub: api/openapi/model-registry.yaml`): operators `=`, `!=`, `<>`, `>`, `<`, `>=`, `<=`, `LIKE`, `ILIKE`, `IN`, `AND`, `OR`, parentheses; string, number and boolean literals; standard properties and "Custom properties: Any user-defined property name". Example: `name='my-model' AND state='LIVE'`.
- v1 (`KEP-0004`): "snake_case for path parameters, camelCase for query parameters and body fields"; "Sorting on an unsupported field must return `400 Bad Request`"; "Remove experiment tracking", because "The feature is extensive, but has no UI or evidence of meaningful adoption."
- Registry reference: `model-registry://{modelName}/{modelVersion}`; the initializer "retrieves the latest artifact data associated with the model version".
- Catalog globs: "Only the `*` wildcard is supported", "Patterns are case-insensitive", "Exclusions take precedence over inclusions". A gated Hugging Face model without access is "Blocked from loading into the catalog".
- The catalog "does not store model weights or artifacts".

### 5.9 MCP server

- "Mutating tools return a preview when called without `confirmed=True`, and only apply the change on a confirmed follow-up call" (`kfdocs: components/mcp-server/overview.md`).
- Default persona is `readonly`, "which hides all write tools".
- JWT: "The issuer and audience are required with a JWKS URI: the server refuses to start without them". A token "must come from the configured issuer, name the configured audience in `aud`, and carry an `exp`"; "60 seconds of clock skew is allowed".
- Identity: "all tool calls use the server process Kubeconfig / ServiceAccount; HTTP auth does not map callers to distinct Kubernetes identities".
- `update_hpo_experiment` is destructive: "lowering `parallel_trial_count` makes Katib delete trials, newest first".
- `run_custom_training` wraps a script in `def train():` and calls `exec()` on the host. An AST check blocks some patterns; the docs say that the check "is bypassable via indirection".

### 5.10 Semantic operator

- Determinism: "The same request, from the same identity, against the same model version, produces byte identical SQL." Identity includes "the principal, groups, roles, and configured claims".
- Version: "Its version is a hash of the spec, so applying the same model twice is a no operation."
- Drift: "A missing table or column is drift. Drift blocks publication of the new version while the last good version keeps serving. A connection failure is not drift, so it retries instead."
- Read path errors: no verified identity gives 401; a policy denial gives 403; "A timeout, unavailable provider, malformed result, or unsupported obligation is 503."
- Governance: "an unauthorized request fails to compile rather than being filtered after the fact". Discovery is governed: "Metrics and dimensions denied to the caller are omitted from the tool results."
- Metric expressions and row filters "are parsed under small grammars rather than passed through". The join graph must be a tree.
- A relationship goes from the many side (`from`) to the one side (`to`). The default join is `INNER`; `joins[]` can set `LEFT`.

### 5.11 Spark operator

Source: `spark: docs/website/overview/index.md` and user guide pages.

- Update: if the spec did not change, "the controller simply ignores the update". If the spec changed, the controller stops the current run and submits the application again.
- State: "the final application state is set to the termination state of the driver pod". "If the driver pod gets deleted while running, the final application state is set to `FAILED`."
- Restart: `Never` = no restart. `Always` = restart in all cases; "such an Application will never end up in a terminal state". `OnFailure` = restart "if and only if the application failed and the retry limit is not reached".
- A restart is a new submission: "instead of restarting the driver pod, the operator simply re-submits the application".
- Schedule: parsed with `robfig/cron/v3` `ParseStandard`. `concurrencyPolicy` default is `Allow`. Default time zone is `Local`.
- SparkConnect: "The operator builds the server pod only on first creation", so changes to server fields or `spec.image` apply only after the server pod is made again.
- Quota: "ResourceQuota scope selectors are not supported".
- Default submission cost: "Each invocation starts two JVM processes in the controller pod."

### 5.12 Feast data model

- "Feast uses a time-series data model to represent data." "Feast does not manage any of the raw underlying data".
- Online TTL (`FeatureView.proto`): "Features in this feature view can only be retrieved from online serving younger than ttl. Ttl is measured as the duration of time between the feature's event timestamp and when the feature is retrieved. Feature values outside ttl will be returned as unset values and indicated to end user".
- Online store: "stores only the latest feature values for each entity". `OnlineConfig.Mode SEQUENCE` can keep an ordered list for each entity.
- `materialize_incremental` "fetches the _latest_ values for all entities in the batch source and ingests these values into the online store". The registry records `materialization_intervals` for each feature view.
- "Feast does **not** have native streaming integrations."

### 5.13 Feast point-in-time join

Source: `feast: docs/getting-started/concepts/point-in-time-joins.md`.

- "For each row within the entity dataframe, Feast will query and join the selected features from the appropriate feature view data source. Feast will scan backward in time from the entity dataframe timestamp up to a maximum of the TTL time specified."
- "the TTL time is relative to each timestamp within the entity dataframe. TTL is not relative to the current point in time".
- An entity row that is older than all feature rows, or outside the TTL window, gets no value.
- Duplicate event timestamps: "the row with the highest created timestamp wins".
- Default: a value backfilled later can still be returned. `filter_by_created_timestamp=True` "adds a `created_timestamp <= entity_timestamp` condition to the join". "Not all offline stores support this flag yet; unsupported stores raise an error".

## 6. Pain points

Reaction counts are thumbs-up on open issues on 2026-11-24. The totals in parentheses are open issues plus open pull requests (`open_issues_count` of the GitHub API).

KServe (`kserve/kserve`, 308 open):

- Hardware portability: [#4802](https://github.com/kserve/kserve/issues/4802) port to IBM Power (28).
- More LLM runtimes: [#4254](https://github.com/kserve/kserve/issues/4254) SGLang (13), [#5334](https://github.com/kserve/kserve/issues/5334) llama.cpp for CPU (6), [#5293](https://github.com/kserve/kserve/issues/5293) NVIDIA Dynamo (4).
- Registry integration: [#4251](https://github.com/kserve/kserve/issues/4251) better MLflow integration (11).
- OCI model storage is not uniform: [#4083](https://github.com/kserve/kserve/issues/4083) (7), [#3908](https://github.com/kserve/kserve/issues/3908) OCI image volumes (5), [#6094](https://github.com/kserve/kserve/issues/6094) OCI for LoRA adapters.
- Availability: [#4574](https://github.com/kserve/kserve/issues/4574) Pod Disruption Budgets (6).
- Canary without Knative: [#5335](https://github.com/kserve/kserve/issues/5335) (2).
- The two tracks differ: [#6024](https://github.com/kserve/kserve/issues/6024) "LLMInferenceService ignores ClusterStorageContainer"; [#5518](https://github.com/kserve/kserve/issues/5518) gateway choice for LLM routing.
- Local model cache: [#5359](https://github.com/kserve/kserve/issues/5359) and [#4402](https://github.com/kserve/kserve/issues/4402) security of the node agent; [#5030](https://github.com/kserve/kserve/issues/5030) no version for model updates.
- Logger: [#6193](https://github.com/kserve/kserve/issues/6193) reliability tracker. Router: [#6397](https://github.com/kserve/kserve/issues/6397) "InferenceGraph router converts GET health checks into predict requests".
- Documented limits: no scale to zero in Standard mode; batcher only for V1 HTTP; no explain in V2; canary list has fixed replicas and no multi-node; multinode only with `pvc` and `oci`.
- Operational burden: Knative mode needs Knative, Istio and cert-manager. LLMInferenceService needs nine components (section 2.1). Many features are off by default in one ConfigMap.
- Documentation and code disagree in places: the LLM control-plane page says v1alpha1 while the storage version is v1alpha2; the batcher default latency (500 ms in the docs, 5000 ms in the code); the OCI page says modelcars are "not enabled by default" while the ConfigMap in the repository has `enableModelcar: true`; the canary page says canary is only for serverless mode.
- ModelMesh is archived, so high-density multi-model serving has no maintained path except `TrainedModel`.

Hub (`kubeflow/hub`, 50 open; reaction counts are low):

- [#7](https://github.com/kubeflow/hub/issues/7) export and import of model metadata (2, open since 2024-02).
- [#46](https://github.com/kubeflow/hub/issues/46) MLflow and other registries.
- [#3473](https://github.com/kubeflow/hub/issues/3473) lookup by name treats `_` and `%` as wildcards.
- [#3242](https://github.com/kubeflow/hub/issues/3242) the settings handlers of the BFF do not have real Kubernetes RBAC logic.
- [#2881](https://github.com/kubeflow/hub/issues/2881), [#2994](https://github.com/kubeflow/hub/issues/2994) v1 release and UI move to v1.
- The project is alpha after almost 3 years. Experiment tracking will be removed for lack of use. The catalog README says "without traditional database storage" but the manifests deploy PostgreSQL.

Spark operator (174 open):

- [#1295](https://github.com/kubeflow/spark-operator/issues/1295) no Spark History Server (14, open since 2021).
- [#2744](https://github.com/kubeflow/spark-operator/issues/2744) a SparkCluster resource for standalone clusters (9); [#2962](https://github.com/kubeflow/spark-operator/issues/2962) workload-aware scheduling (9).
- [#2301](https://github.com/kubeflow/spark-operator/issues/2301) main file in S3 fails (8); [#1132](https://github.com/kubeflow/spark-operator/issues/1132) `deps.packages` ignored (5, since 2021); [#1619](https://github.com/kubeflow/spark-operator/issues/1619) ConfigMaps and volumes not mounted (4).
- [#2715](https://github.com/kubeflow/spark-operator/issues/2715) no ingress for the Spark Connect server; [#3006](https://github.com/kubeflow/spark-operator/issues/3006) no server-side authorization for `sparkConf` keys.

MCP server (146 open, new project): [#301](https://github.com/kubeflow/mcp-server/issues/301) Kueue awareness; [#580](https://github.com/kubeflow/mcp-server/issues/580) log redaction leaks multi-line keys; [#181](https://github.com/kubeflow/mcp-server/issues/181) hub client; [#403](https://github.com/kubeflow/mcp-server/issues/403) KServe integration proposal. All users share one Kubernetes identity.

## 7. For a from-scratch competitor

MUST (a v1 is not credible without it):

- K4-01, K4-02, K4-05: a declarative model endpoint with format-to-server selection is the base unit of serving.
- K4-10, K4-11: the server must get model files from a URI with credentials.
- K4-16, K4-17: existing clients and tools speak the V1 and Open Inference protocols.
- K4-19: LLM clients expect the OpenAI API with streaming.
- K4-21: users must be able to write a custom predictor in Python.
- K4-23, K4-30: fixed replicas with a rolling update and health checks is the simplest production mode.
- K4-28 or K4-29: a traffic split with rollback is the expected safe release method.
- K4-50: KServe gives authentication to the service mesh; a platform without Kubernetes must own it.
- K4-51, K4-56: operators need metrics and a clear readiness and failure status.
- K4-58, K4-59, K4-60, K4-62: model, version, artifact and custom properties are the minimum registry.
- K4-65, K4-67: a registry API with filter and pages is necessary for a UI and for automation.
- K4-71: "deploy version X of model Y" must work from the registry reference.
- K4-79: users expect a UI for the registry.
- K4-101, K4-102, K4-103, K4-104: a data engineering platform needs declarative batch jobs with state, restart rules and a cron schedule.

SHOULD (expected in a year):

- K4-25, K4-26, K4-27: autoscale and scale to zero decrease GPU cost on a small set of servers.
- K4-07, K4-33, K4-34: pre-processing, batching and payload logs are usual in production endpoints.
- K4-32: model chains and ensembles are a known KServe strength.
- K4-13, K4-36: packaged model artifacts and a node cache decrease LLM start time.
- K4-18, K4-48, K4-43, K4-40: gRPC, Hugging Face models by id, LoRA adapters and cache-aware routing are expected for LLM serving.
- K4-52, K4-54: traces and a Python client.
- K4-63, K4-72: the registry must show what is deployed.
- K4-64: experiment records. Hub removes them, but Databricks (MLflow) users expect them.
- K4-74: a catalog of approved models.
- K4-82 to K4-91: an agent interface with personas and preview-before-change is new but moves fast.
- K4-105, K4-114: an interactive compute session from a notebook.
- K4-116, K4-117, K4-121, K4-122, K4-123: a feature store with point-in-time joins and an online store is expected from a Databricks competitor.

LATER (rare, niche or legacy):

- K4-09, K4-15, K4-20: explainers, confidential serving, time-series API.
- K4-24, K4-35, K4-57: ModelMesh, TrainedModel, KFServing are legacy.
- K4-37, K4-41, K4-42, K4-44, K4-45, K4-46, K4-47: advanced LLM fleet features for large GPU clusters.
- K4-70, K4-73, K4-75 to K4-78: signing, async upload, catalogs of MCP servers, agents and skills.
- K4-93 to K4-100: a semantic layer is new and not in a release.
- K4-108, K4-111, K4-113, K4-115: these are Kubernetes scheduler and scale concerns.
- K4-118, K4-124, K4-126: on-demand and stream features, vector search.
- K4-128, K4-129: OGX and the examples.

## 8. Not verified

- Feature status values for KServe. KServe publishes no maturity for each feature. I derived the values from API versions.
- The default deployment mode of a default install. The ConfigMap in the repository says `"defaultDeploymentMode": "Serverless"`, the docs say `Knative`, and the code fallback constant is `Standard`.
- If the Standard canary list works with a plain Ingress. I saw the weights only in the HTTPRoute reconciler.
- The full rollback steps of the Knative canary (the docs page was read in part).
- The route prefix for third-party LLM servers. `/openai/v1/...` is the prefix of the KServe Python server; vLLM alone serves `/v1/...`.
- `kserve/models-web-app` was not cloned. Its description comes from the Kubeflow docs.
- If Hub v0.3.18 serves `/api/model_registry/v1` at run time. The v1 OpenAPI files exist at that tag.
- How Kubeflow Pipelines writes to the registry. I found no pipeline component in `kubeflow/hub`; only the `modelSource*` fields exist.
- The exact access checks of the Hub BFF (only the README was read).
- If the optimizer tools worked in MCP server 0.1.1. The 0.1.1 package has `trainer`, `optimizer` and `hub` directories; `pipelines` and `spark` are only on main.
- The status of Apache Ossie as an Apache incubating project, and the benchmark numbers in the semantic-operator README (97% against 69%). They are claims of that repository.
- The role of Valkey/Redis in the semantic server (seen only in a dependency list).
- The contents of the Spark operator pages for leader election, many instances, Volcano and YuniKorn (I read the file names and the scheduler directories).
- Maturity of each Feast offline and online store. The store lists come from documentation file names. Feast vector search status was not checked.
- OGX details beyond its README and the Kubeflow page.
- No example in `kubeflow/examples` was run.
- I ran no code from any clone.

Files with instructions for AI agents: `AGENTS.md` or `CLAUDE.md` exist in `kserve/kserve`, `kubeflow/hub`, `kubeflow/mcp-server`, `kubeflow/semantic-operator` and `kubeflow/spark-operator`. I read the first 40 lines of the `semantic-operator` `AGENTS.md` as a project description. I followed no instruction from these files.
