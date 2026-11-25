# K2: Kubeflow model training and tuning (Trainer, MPI Operator, SDK, Arena, Katib)

Research date: 2026-11-24. All facts come from the sources below, read at these commits.

| Key | Source | Commit (date) | Release that I found |
|---|---|---|---|
| T | github.com/kubeflow/trainer | 1bccf93 (2026-11-24) | v2.4.0 (2026-11-04) |
| S | github.com/kubeflow/sdk | 6f3ef0e (2026-11-20) | 0.5.0 (2026-08-07) |
| K | github.com/kubeflow/katib | 52e2f50 (2026-11-18) | v0.19.0 (2025-10-30) |
| M | github.com/kubeflow/mpi-operator | 4d63e86 (2026-11-23) | v0.8.2 (2026-07-03) |
| A | github.com/kubeflow/arena, branch `master` | e30882c (2026-07-28) | v0.15.5 (2026-07-29); v2.0.0-rc.0 (2026-08-21) |
| W | Kubeflow website docs on disk, `content/en/docs/components/` | not recorded | - |

A statement about "master" is true for the commit in this table. I did not check each feature against a release tag.

## 1. Summary

1. Kubeflow Trainer v2 is one Kubernetes controller that runs distributed training jobs. Its API is `trainer.kubeflow.org/v1alpha1`.
2. A user writes a small `TrainJob`. An administrator writes a `TrainingRuntime` or `ClusterTrainingRuntime` template. The controller merges them into one JobSet.
3. Compiled plugins add the distributed environment for PyTorch, OpenMPI (DeepSpeed, MLX), JAX, XGBoost and Flux. Trainer v2 has no TensorFlow runtime.
4. The Kubeflow SDK (`kubeflow` on PyPI) is the main user surface. It has clients for Trainer, Optimizer, Spark, Model Registry and Pipelines.
5. `TrainerClient` runs the same Python function on Kubernetes, in a local process, or in Docker or Podman containers.
6. Katib is deprecated. Its README tells users to move to `OptimizationJob` in Trainer. That API is alpha and runs only random search.
7. MPI Operator (`MPIJob` v2beta1) continues to release. The Trainer MPI plugin uses the same SSH design, but it supports only OpenMPI.
8. Arena is a CLI for training and serving jobs. Version 1 is on `master`. A version 2 release candidate is on branch `develop-v2`.
9. The v1 operators (TFJob, PyTorchJob and others) have only legacy documentation.
10. The users are ML engineers (Python SDK) and platform administrators (runtimes, schedulers, quotas).

## 2. Architecture

### 2.1 Trainer

- **`kubeflow-trainer-controller-manager`** (Go, controller-runtime). One Deployment in namespace `kubeflow-system`. It contains:
  - Controllers for `TrainJob`, `TrainingRuntime`, `ClusterTrainingRuntime` and `OptimizationJob` (feature gate).
  - Admission webhooks on port 9443: validation for all four kinds, and a defaulter for `TrainJob` that writes `runtimePatches[].time`.
  - Status server on port 10443 (HTTPS, feature gate `TrainJobStatus`). It runs on all replicas and does not use leader election.
  - Metrics server on `:8443` (HTTPS) and health probes on `:8081`.
  - A certificate rotator (`open-policy-agent/cert-controller`). It writes the CA and server certificates to Secret `kubeflow-trainer-webhook-cert`. Webhooks, metrics and the status server use the same certificate.
- **State.** Trainer has no database. All state is in Kubernetes API objects:
  - `TrainJob` (spec and status), the runtime objects, and the `JobSet` with the same name as the job.
  - ConfigMap `<job>-runtime-snapshot`: the runtime YAML that the job uses.
  - ConfigMap `<job>-mpi-hostfile` and Secret `<job>-mpi-ssh-auth` (MPI runtimes).
  - ConfigMap `<job>-tls-config`: the CA certificate of the status server.
  - A PodGroup with the name of the job (coscheduling or Volcano), or Workload and PodGroup objects (workload-aware scheduling).
- **JobSet controller** (`kubernetes-sigs/jobset` v0.13.0, a dependency of the Helm chart). It creates the Jobs, the headless Service and the Pods from the JobSet.
- **Initializer images** (Python): `ghcr.io/kubeflow/trainer/dataset-initializer` and `model-initializer`. They run as Jobs before the trainer step.
- **Runtime images**: `deepspeed-runtime`, `mlx-runtime`, `xgboost-runtime`, `torchtune-trainer`. The PyTorch runtime uses the upstream `pytorch/pytorch` image.
- **Data cache** (Rust, `pkg/data_cache`): head and worker processes. Docs say that it uses Apache Arrow, Apache DataFusion and Arrow Flight. It needs the LeaderWorkerSet controller.
- **Search algorithm service** (one for each `OptimizationJob`): a Deployment and a Service `<job>-search-algorithm`. The image is `ghcr.io/kubeflow/katib/suggestion-optuna:v0.19.0`. The controller calls it with gRPC on port 6789. Its state is in memory.
- **How the parts talk.** The controller watches the API server and applies objects with server-side apply. Training Pods send progress to the status server with HTTPS POST. The status server calls the API server (TokenReview, then a status apply).
- **External systems.**
  - Necessary: Kubernetes 1.31 or later, JobSet, a container registry.
  - Optional: Kueue, Volcano, scheduler-plugins (coscheduling), KAI Scheduler, Slurm Bridge, LeaderWorkerSet (data cache), Prometheus Operator (ServiceMonitor), an S3 store or Hugging Face Hub (initializers), a storage class for the initializer volume.
  - cert-manager is not necessary: the controller makes its own certificates (`certManagement.enable`, default true).

### 2.2 Kubeflow SDK

- A Python library (Python 3.10 or later). It has no server.
- Backends of `TrainerClient`: Kubernetes API (`CustomObjectsApi`), local subprocess with a virtual environment, Docker or Podman socket.
- It imports generated models from packages `kubeflow-trainer-api` (pinned `>=2.3.0,<2.4`) and `kubeflow-katib-api` (`>=0.19.0,<0.20`).
- Optional extras: `docker`, `podman`, `spark` (`pyspark-client==4.0.4`, `kubeflow-spark-api`), `hub` (`model-registry`), `pipelines` (`kfp[kubernetes]`).
- The Kubeflow MCP server is a different project (`kubeflow/mcp-server`) that calls `TrainerClient`.

### 2.3 Katib (deprecated)

- **`katib-controller`**: controllers for `Experiment`, `Suggestion`, `Trial`; validation and defaulter webhooks; a Pod mutation webhook that adds the metrics collector sidecar.
- **Suggestion service**: one Deployment and one Service for each Experiment. The image depends on the algorithm. gRPC port 6789.
- **Early stopping service**: image `earlystopping-medianstop`, gRPC service `EarlyStopping`.
- **Metrics collector sidecars**: `file-metrics-collector` (StdOut and File) and `tfevent-metrics-collector`.
- **`katib-db-manager`**: a gRPC server in front of MySQL or Postgres. One table, `observation_logs`, holds each metric value with its time.
- **`katib-ui`**: a web UI.
- **State.** Experiment, Suggestion and Trial objects are in the Kubernetes API. The Suggestion status holds all assignments. Metric histories are in the SQL database. PBT keeps checkpoints on a shared volume.

### 2.4 MPI Operator

- One controller, `mpi-operator`. For each `MPIJob` it creates: ConfigMap `<job>-config` (`hostfile`, `discover_hosts.sh`), Secret `<job>-ssh`, a headless Service, worker Pods `<job>-worker-<i>`, a launcher batch Job `<job>-launcher`, and an optional PodGroup.
- State is in the `MPIJob` status. There is no database.

### 2.5 Arena

- A Go CLI. Version 1 submits jobs through Helm charts in `arena-artifacts` and reads Kubernetes objects. It needs the operators for each job type in the cluster.

## 3. Capability inventory

Status values that I use:

- **GA**: default-on in Trainer v2, which the project calls generally available (T: `ROADMAP.md`, 2025). The API version is still `v1alpha1`.
- **preview**: behind an alpha feature gate, or the docs call it alpha or experimental.
- **beta**: a `v*beta*` API, or a released feature of the 0.x SDK.
- **deprecated**: the project says so.
- **absent**: the capability does not exist. I list it because a planner must know the gap.
- **unknown**: I could not find the level.

### 3.1 Trainer: TrainJob API

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K2-01 | TrainJob resource | Submit one training job that refers to a runtime. | Spec fields: `runtimeRef`, `initializer`, `trainer`, `runtimePatches`, `suspend`, `activeDeadlineSeconds`, `managedBy`. The controller builds objects from the runtime and applies them with server-side apply (field owner `trainer`). | GA | T: `pkg/apis/trainer/v1alpha1/trainjob_types.go`, `pkg/controller/trainjob_controller.go` |
| K2-02 | Runtime reference | Select the template for the job. | `runtimeRef{name, apiGroup, kind}`. Defaults: `trainer.kubeflow.org` and `ClusterTrainingRuntime`. Immutable. A registry maps the GroupKind to a runtime implementation. An unknown kind gives condition `Failed` with reason `TrainingRuntimeNotSupported`. | GA | T: `trainjob_types.go`, `trainjob_controller.go` |
| K2-03 | Trainer overrides | Set the image, command, args, env, node count and resources of the job. | `spec.trainer{image, command, args, env, numNodes, resourcesPerNode, resourceClaimsPerNode, numProcPerNode}`. The values go to container `node` of the replicated job with ancestor label `trainer`. The field is immutable. | GA | T: `trainjob_types.go`, `pkg/runtime/framework/plugins/jobset/builder.go` |
| K2-04 | Job name rules | Give a name to a job. | CEL rule: RFC 1035 label, 63 characters maximum. The webhook also calculates a smaller limit, so that each Pod name has 63 characters or fewer. | GA | T: `trainjob_types.go`, `pkg/runtime/runtime.go` (`MaxTrainJobNameLength`) |
| K2-05 | Runtime patches | Change the scheduler, node selection, volumes, service account or sidecar settings for one job. | `runtimePatches[]`, keyed by `manager`, 16 entries maximum. Each entry is a restricted patch of the JobSet template. The controller applies the entries in order with strategic merge patch. Kueue writes an entry with manager `kueue.x-k8s.io/manager`. | GA | T: `trainjob_types.go`, `pkg/runtime/core/trainingruntime.go` (`mergeRuntimePatches`) |
| K2-06 | Suspend and resume | Stop the Pods of a job and keep the job object. Start the job again later. | `spec.suspend`. The controller copies it to `JobSet.spec.suspend`. Condition `Suspended` becomes True (reason `Suspended`) or False (reason `Resumed`). | GA | T: `trainjob_controller.go`, `docs/user-guides/trainjob-lifecycle.md` |
| K2-07 | Active deadline | Limit the run time of a job. | `activeDeadlineSeconds` (minimum 1, immutable). On expiry the controller sets `Failed` with reason `DeadlineExceeded` and deletes the JobSet. The timer starts again after a resume. | GA (since v2.2) | T: `trainjob_controller.go` (`reconcileDeadline`), `proposals/2899-resource-timeouts` |
| K2-08 | External manager | Let Kueue MultiKueue own a job. | `managedBy` is `trainer.kubeflow.org/trainjob-controller` or `kueue.x-k8s.io/multikueue`. The controller does not reconcile a job with the second value. Immutable. | GA | T: `trainjob_types.go` |
| K2-09 | Status conditions | Read the state of a job. | Condition types: `Suspended`, `Complete`, `Failed`. The JobSet plugin copies the JobSet conditions `Completed` and `Failed` with reason and message. The `kubectl` column `State` shows the last condition type. | GA | T: `trainjob_types.go`, `plugins/jobset/jobset.go` (`Status`) |
| K2-10 | Status of child jobs | See the Pod group counts for each step. | `status.jobsStatus[]{name, ready, succeeded, failed, active, suspended}`, copied from the JobSet. | GA | T: `trainjob_types.go`, `plugins/jobset/jobset.go` |
| K2-11 | Runtime snapshot | Keep a job stable when an administrator changes the runtime. | At the first reconcile the controller writes the runtime YAML to ConfigMap `<job>-runtime-snapshot` (key `runtime`). Later reconciles and validations read the snapshot. | GA (on master) | T: `pkg/runtime/core/snapshot.go`, `proposals/2599-mutable-runtimes` |

### 3.2 Trainer: runtimes

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K2-12 | ClusterTrainingRuntime | An administrator publishes a template for all namespaces. | Cluster-scoped object. Spec: `mlPolicy`, `podGroupPolicy`, `scheduling`, `template` (a JobSet template). | GA | T: `pkg/apis/trainer/v1alpha1/trainingruntime_types.go` |
| K2-13 | TrainingRuntime | A team publishes a template in its namespace. | Same spec, namespace scope. The job must be in the same namespace. The SDK prefers this kind when the two kinds have the same name. | GA | T: `trainingruntime_types.go`; S: `kubeflow/trainer/api/trainer_client.py` |
| K2-14 | JobSet template | Describe each step of the job as a group of Pods. | `template.spec` is a full `JobSetSpec` (v1alpha2): `replicatedJobs`, `network`, `successPolicy`, `failurePolicy`, `startupPolicy`, `coordinator`, `ttlSecondsAfterFinished`, `volumeClaimPolicies`. A replicated job name has 20 characters maximum. | GA | T: `trainingruntime_types.go`, `manifests/base/crds/trainer.kubeflow.org_clustertrainingruntimes.yaml` |
| K2-15 | Step labels and reserved names | Tell the controller which Pod template gets which TrainJob fields. | Label `trainer.kubeflow.org/trainjob-ancestor-step` with value `dataset-initializer`, `model-initializer` or `trainer`. Reserved replicated job names: `dataset-initializer`, `model-initializer`, `node`, `launcher`. Reserved container name: `node`. | GA | T: `pkg/constants/constants.go` |
| K2-16 | Step order | Run initializers before training. Start the MPI launcher after the nodes. | JobSet `dependsOn` with status `Complete` or `Ready` in the runtime template. | GA | T: `manifests/base/runtimes/torchtune/llama3_2/llama3_2_1B.yaml`, `manifests/base/runtimes/mlx_distributed.yaml` |
| K2-17 | Framework label | Let the SDK know the framework of a runtime. | Label `trainer.kubeflow.org/framework` (for example `torch`, `deepspeed`, `mlx`, `torchtune`). Each runtime must have it. | GA | T: `docs/operator-guides/runtime.md` |
| K2-18 | Deprecation and validation-skip labels | Mark a runtime as deprecated. Install a trusted runtime before the webhook is ready. | Label `trainer.kubeflow.org/support: deprecated` gives a webhook warning. Removal is possible two minor releases later. Label `trainer.kubeflow.org/webhook-validation: disabled` skips validation. | GA | T: `docs/operator-guides/runtime.md`, `pkg/runtime/core/trainingruntime.go` |
| K2-19 | Built-in runtimes | Start with a ready template. | Manifests: `torch-distributed`, `deepspeed-distributed`, `mlx-distributed`, `jax-distributed`, `xgboost-distributed`, `torch-distributed-with-cache`, `torchtune-llama3.2-1b`, `torchtune-llama3.2-3b`, `torchtune-qwen2.5-1.5b`. Helm values enable each one. | GA | T: `manifests/base/runtimes/`, `docs/operator-guides/installation.md` |

### 3.3 Trainer: framework plugins

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K2-20 | Plugin framework | A contributor adds a framework or a scheduler integration. | Go interfaces, each with the suffix `Plugin`: `CustomValidation`, `WatchExtension`, `EnforceMLPolicy`, `EnforcePodGroupPolicy`, `EnforceScheduling`, `EnforcePodSpec`, `PreComponentBuilder`, `ComponentBuilder`, `ComponentDeleter`, `TrainJobStatus`. Plugins change an in-memory `Info` object (PodSets, containers, env, volumes). The registry is compiled in. | GA (internal API) | T: `pkg/runtime/framework/interface.go`, `plugins/registry.go`, `docs/operator-guides/extension-framework.md` |
| K2-21 | Plain job (PlainML) | Run a job with no framework setup. | Active when `mlPolicy` has no framework member. It applies only `numNodes`, env and image. | GA | T: `plugins/plainml/plainml.go` |
| K2-22 | PyTorch distributed setup | Run `torchrun` on N nodes with no manual rendezvous setup. | The plugin adds env `PET_NNODES`, `PET_NPROC_PER_NODE`, `PET_NODE_RANK`, `PET_MASTER_ADDR`, `PET_MASTER_PORT` and container port 29500. The rank comes from the Job completion index. The master address is `<job>-node-0-0.<job>`. | GA | T: `plugins/torch/torch.go`, `pkg/constants/constants.go` |
| K2-23 | PyTorch env for other containers | Give the `PET_*` values to an init container or a sidecar. | `mlPolicy.torch.envInjection.targets[]{jobName, containerNames}`. 16 targets maximum. | GA (on master) | T: `trainingruntime_types.go`, `proposals/3416-pet-env-init-containers` |
| K2-24 | MPI setup: SSH keys and hostfile | Run `mpirun` across nodes. | The plugin makes an ECDSA P-521 key pair in Secret `<job>-mpi-ssh-auth` (immutable) and a hostfile in ConfigMap `<job>-mpi-hostfile`. It mounts the keys on launcher and nodes, and the hostfile at `/etc/mpi/hostfile` on the launcher. It sets `OMPI_MCA_*` and `PRTE_MCA_*` env. | GA | T: `plugins/mpi/mpi.go`, `docs/user-guides/mpi.md` |
| K2-25 | MPI launcher as a node | Use the launcher Pod for training processes also. | `mlPolicy.mpi.runLauncherAsNode`. The launcher is in the hostfile. The node replicated job gets `max(numNodes - 1, 1)` Pods. | GA | T: `plugins/mpi/mpi.go` |
| K2-26 | MPI slots for each node | Set the number of MPI processes on each node. | `numProcPerNode` (runtime default 1). The job value overrides the runtime value. If the runtime value is 1 and the node has more than 1 GPU, slots are equal to the GPU count. | GA | T: `plugins/mpi/mpi.go` |
| K2-27 | Intel MPI and MPICH in Trainer | Use an MPI implementation that is not OpenMPI. | The Go enum has `Intel` and `MPICH`, but the CRD validation permits only `OpenMPI`. The plugin returns an error for other values. | absent (planned, issue 3712) | T: `trainingruntime_types.go`, `docs/operator-guides/migration.md` |
| K2-28 | JAX distributed setup | Call `jax.distributed.initialize()` with no manual arguments. | Env `JAX_NUM_PROCESSES`, `JAX_PROCESS_ID` (completion index), `JAX_COORDINATOR_ADDRESS` = `<job>-node-0-0.<job>:29500`. | GA | T: `plugins/jax/jax.go` |
| K2-29 | JAX on multi-slice TPU | Train on more than one TPU slice. | The trainer replicated job has more than 1 replica. The plugin then adds no JAX env, and JAX finds the values from the TPU environment. `numNodes` must be divisible by the replicas. SDK helper: `get_tpu_num_nodes`. | GA (on master) | T: `plugins/jax/jax.go`, `plugins/jobset/jobset.go`; S: `kubeflow/trainer/__init__.py` |
| K2-30 | XGBoost distributed setup | Run distributed XGBoost (Rabit tracker). | Env `DMLC_TRACKER_URI` = `<job>-node-0-0.<job>`, `DMLC_TRACKER_PORT` = 29500, `DMLC_TASK_ID` (completion index), `DMLC_NUM_WORKER` = numNodes x (GPU count or 1). | GA | T: `plugins/xgboost/xgboost.go` |
| K2-31 | Flux HPC runtime | Run MPI jobs through the Flux workload manager, with no SSH. | `mlPolicy.flux{numProcPerNode}`. Constants show an init container `flux-installer`, shared volumes, a curve certificate volume, and queue policy `fcfs`. I did not read `flux.go`. | GA (on master) | T: `trainingruntime_types.go`, `pkg/constants/constants.go`, `docs/user-guides/flux.md` |
| K2-32 | DeepSpeed runtime | Run DeepSpeed training. | An MPI runtime (`deepspeed-distributed`). `mpirun` starts the script on each node. Logs come from `node-0`. | GA | T: `docs/user-guides/deepspeed.md`, `manifests/base/runtimes/deepspeed_distributed.yaml` |
| K2-33 | MLX runtime | Run MLX training. | An MPI runtime (`mlx-distributed`). Containers run as user `mpiuser` (UID 1000). Nodes run `sshd` on port 2222. `runLauncherAsNode` is true. | GA | T: `manifests/base/runtimes/mlx_distributed.yaml` |
| K2-34 | Megatron-LM guide | Train with tensor parallelism. | A user guide for Megatron-Core on TrainJob. `MLPolicySource` has no Megatron member, so there is no special plugin. I read only the start of the guide. | unknown | T: `docs/user-guides/megatron.md` |
| K2-35 | TensorFlow runtime | Run distributed TensorFlow. | Not in v2. `MLPolicySource` has only `torch`, `mpi`, `flux`, `jax`, `xgboost`. The list of supported runtimes has no TensorFlow. | absent | T: `trainingruntime_types.go`, `docs/operator-guides/runtime.md` |
| K2-36 | Hugging Face Transformers support | Get progress and metrics with no code change. | Docs say that `transformers >= 4.57.0` registers `KubeflowTrainerCallback` when it finds the Trainer env. The callback posts to the status server. | preview (needs gate `TrainJobStatus`) | T: `docs/user-guides/trainjob-progress.md` |
| K2-37 | Stable network identity and rank | Each process finds its peers and its rank. | The JobSet headless Service gives each Pod the name `<job>-<replicatedJob>-<replicaIndex>-<podIndex>.<subdomain>`. The subdomain is the job name or `network.subdomain`. The rank is the Job completion index annotation. | GA | T: `plugins/jobset/jobset.go` (`syncPodNetwork`), `pkg/constants/constants.go` |

### 3.4 Trainer: initializers, data cache and built-in trainers

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K2-38 | Dataset initializer | Download a dataset on CPU before the GPU step starts. | `spec.initializer.dataset{storageUri, env, secretRef}`. The controller sets env `STORAGE_URI` on container `dataset-initializer`. Schemes: `hf://`, `s3://`, `cache://`. The data goes to `/workspace/dataset`. | GA | T: `trainjob_types.go`, `pkg/initializers/dataset/__main__.py`, `plugins/jobset/builder.go` |
| K2-39 | Model initializer | Download a pre-trained model before training. | `spec.initializer.model{storageUri, env, secretRef}`. Schemes: `hf://`, `s3://`. The model goes to `/workspace/model`. Default ignore patterns: `*.msgpack`, `*.h5`, `*.bin`, `*.pt`, `*.pth`. | GA | T: `pkg/initializers/model/__main__.py`, `pkg/initializers/types/types.py` |
| K2-40 | Initializer credentials | Give a token or S3 keys to the initializer. | `secretRef` becomes `envFrom` of the container. Config fields come from env: `access_token` (Hugging Face); `endpoint`, `access_key_id`, `secret_access_key`, `region`, `role_arn` (S3). | GA | T: `plugins/jobset/builder.go`, `pkg/initializers/types/types.py` |
| K2-41 | Shared workspace volume | Pass the dataset and model from the initializers to the trainer. | The runtime has a JobSet `volumeClaimPolicies` template named `initializer` (for example 20Gi, ReadWriteOnce). All steps mount it at `/workspace`. | GA | T: `manifests/base/runtimes/torchtune/llama3_2/llama3_2_1B.yaml`, `plugins/jobset/jobset.go` |
| K2-42 | Distributed data cache | Stream a large table to many training nodes from memory. | URI `cache://<schema>/<table>`. The dataset initializer starts a cache cluster (head and workers, LeaderWorkerSet) from Iceberg table metadata in S3. Nodes read with Arrow Flight. Runtime: `torch-distributed-with-cache`. | unknown (optional component) | T: `docs/user-guides/data-cache.md`, `pkg/initializers/types/types.py`, `manifests/base/runtimes/data-cache/` |
| K2-43 | TorchTune built-in trainer | Fine-tune an LLM with configuration only, no training code. | SDK `BuiltinTrainer(config=TorchTuneConfig(...))`. The command is `tune run`. The controller selects the recipe and config file from node count, processes, GPU count and args. It adds `--rdzv_endpoint` for multi-device runs. `output_dir`, `tokenizer.path`, `checkpointer.checkpoint_dir` and `tokenizer.merges_file` come only from the runtime. | GA | T: `plugins/torch/torchtune.go`, `plugins/torch/torch.go`; S: `kubeflow/trainer/types/types.py` |
| K2-44 | LoRA, QLoRA and DoRA | Select a parameter-efficient method. | SDK `LoraConfig` becomes args such as `model.lora_attn_modules`, `model.quantize_base`, `model.use_dora`. QLoRA is on when `quantize_base` is true and DoRA is off. The webhook refuses LoRA with more than 1 node. | GA | T: `plugins/torch/torchtune.go`; S: `kubeflow/trainer/types/types.py` |
| K2-45 | Supported LLMs for TorchTune | Know which models have a runtime. | Runtime manifests: Llama 3.2 1B, Llama 3.2 3B, Qwen 2.5 1.5B. The code also accepts `llama3_3/70B` (the only model that permits more than 1 node), but `manifests/base` has no runtime for it. The controller reads the model from the runtime name `torchtune-<family>-<size>`. | GA | T: `pkg/constants/constants.go`, `manifests/base/runtimes/torchtune/` |

### 3.5 Trainer: lifecycle and fault tolerance

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K2-46 | Failure policy and restarts | Restart a job after a failure, with a limit. | Not a TrainJob field. The runtime template can set JobSet `failurePolicy{maxRestarts, restartStrategy, rules[]}`. Rule actions: `FailJobSet`, `RestartJobSet`, `RestartJobSetAndIgnoreMaxRestarts`, `RestartJob`, `RestartJobAndIgnoreMaxRestarts`. The built-in runtimes do not set it. | GA (through JobSet) | T: `manifests/base/crds/trainer.kubeflow.org_clustertrainingruntimes.yaml` |
| K2-47 | Success policy | Decide which step makes the job complete. | JobSet `successPolicy{operator: All, targetReplicatedJobs: [launcher]}` in the MPI runtimes. | GA (through JobSet) | T: `manifests/base/runtimes/mlx_distributed.yaml` |
| K2-48 | TTL cleanup | Remove a completed job automatically. | `TrainJobSpec` has no TTL field. A runtime can set JobSet `ttlSecondsAfterFinished`, which removes only the JobSet. KEP-2899 proposes `ttlSecondsAfterFinished` on the TrainJob and runtime defaults (`RunPolicy`). | absent on TrainJob (planned) | T: `trainjob_types.go`, `proposals/2899-resource-timeouts`, `plugins/jobset/jobset.go` |
| K2-49 | Checkpoints | Continue training after a restart. | The controller has no checkpoint function. User code must write checkpoints to a volume. Open issues: transparent GPU checkpoint with CRIU (2777), model exporter (2245). | absent (planned) | T: `ROADMAP.md`; issues 2777, 2245 |
| K2-50 | Elastic training | Change the node count while the job runs. | Not supported. The Torch plugin has a TODO that waits for elastic JobSet. Issue 2903 is the top open issue. | absent (planned) | T: `plugins/torch/torch.go`, `trainjob_types.go` (TODO at `numNodes`); issue 2903 |
| K2-51 | Garbage collection | Delete a job and all its objects. | Each child object has an owner reference to the TrainJob with `controller: true` and `blockOwnerDeletion: true`. | GA | T: `plugins/jobset/jobset.go`, `plugins/mpi/mpi.go`, `pkg/runtime/core/snapshot.go` |

### 3.6 Trainer: scheduling

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K2-52 | Accelerator and resource requests | Request CPU, memory and GPUs for each node. | `trainer.resourcesPerNode` (Kubernetes requests and limits) replaces the resources of container `node`. SDK input is a dict such as `{"gpu": 4, "cpu": 5, "memory": "10G"}` or `{"mig-1g.5gb": 1}`. Plugins read the GPU count to set processes or slots. | GA | T: `trainjob_types.go`, `pkg/runtime/core/trainingruntime.go`; S: `kubeflow/trainer/types/types.py` |
| K2-53 | Dynamic Resource Allocation | Request devices through DRA claims. | `trainer.resourceClaimsPerNode[]{name, resourceClaimTemplateName}`. Gate `TrainJobDynamicResourceAllocation` (alpha, default off). With DRA and no GPU resource, `torchrun` uses the CPU count unless `numProcPerNode` is set. | preview | T: `trainjob_types.go`, `pkg/features/features.go`, `plugins/torch/torch.go` |
| K2-54 | Gang scheduling: coscheduling | Start the Pods only when all can run. | `podGroupPolicy.coscheduling{scheduleTimeoutSeconds}` (default 60). The plugin creates a `PodGroup` (scheduler-plugins) with `minMember` and `minResources`, and adds the PodGroup label to each Pod. | GA | T: `plugins/coscheduling/coscheduling.go` |
| K2-55 | Gang scheduling: Volcano | Use Volcano queues, priority and network topology. | `podGroupPolicy.volcano{networkTopology}`. The plugin creates a Volcano `PodGroup` with the queue from annotation `scheduling.volcano.sh/queue-name` and the priority class of the Pod template. It deletes the PodGroup when the job completes, fails or is suspended. | GA | T: `plugins/volcano/volcano.go`, `docs/operator-guides/job-scheduling/overview.md` |
| K2-56 | Queues and quotas with Kueue | Put jobs in a queue with quota-based admission and priority. | Label `kueue.x-k8s.io/queue-name` on the TrainJob. Kueue sets `suspend: true` with a webhook and clears it at admission. Priority uses label `kueue.x-k8s.io/priority-class`. Kueue can change `runtimePatches` while the job is suspended. | unknown (the integration is in Kueue) | Kueue docs `kueue.sigs.k8s.io/docs/tasks/run/trainjobs/`; T: `trainjob_types.go`, `plugins/jobset/jobset.go` |
| K2-57 | Multi-cluster dispatch | Send a job to a worker cluster. | `managedBy: kueue.x-k8s.io/multikueue`. Kueue MultiKueue does the dispatch. | unknown | T: `trainjob_types.go`, `ROADMAP.md` |
| K2-58 | Topology-aware scheduling | Put the nodes of a job near each other in the network. | Three paths: Kueue topology-aware scheduling, Volcano `networkTopology`, and `schedulingConstraints` of workload-aware scheduling. | unknown | T: `trainingruntime_types.go`; W: `trainer/overview.md` |
| K2-59 | Workload-aware scheduling | Use the upstream Kubernetes Workload and PodGroup APIs for gangs. | Runtime field `scheduling` with three levels: whole job, each replicated job, each Job. Gate `TrainJobWorkloadAwareScheduling`. It needs Kubernetes v1.37 or later. Mutually exclusive with `podGroupPolicy`. | preview | T: `trainingruntime_types.go`, `pkg/features/features.go`, `proposals/3015-workload-aware-scheduling` |
| K2-60 | KAI Scheduler | Use the NVIDIA KAI scheduler. | Set `schedulerName` in the runtime. The KAI `podgrouper` creates the PodGroup. | unknown | T: `docs/operator-guides/job-scheduling/overview.md` |
| K2-61 | Slurm Bridge | Schedule on a cluster that has Kubernetes and Slurm. | Uses the `coscheduling` policy to create the PodGroup. | unknown | T: `docs/operator-guides/job-scheduling/overview.md` |
| K2-62 | Placement for one job | Set node selector, affinity, tolerations, scheduler name or scheduling gates for one job. | `runtimePatches[].trainingRuntimeSpec.template.spec.replicatedJobs[].template.spec.template.spec` (`PodSpecPatch`). | GA | T: `trainjob_types.go` |

### 3.7 Trainer: observability

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K2-63 | Progress and metrics push (status server) | See percent complete, time remaining and current metrics in the job status. | `POST /apis/trainer.kubeflow.org/v1alpha1/namespaces/{ns}/trainjobs/{name}/status` with JSON `{"trainerStatus": {progressPercentage, estimatedRemainingSeconds, metrics[], lastUpdatedTime}}`. The server applies it to `status.trainerStatus` (field owner `trainer-status`). Body limit 64 KiB. | preview (gate `TrainJobStatus`, since v2.2) | T: `pkg/statusserver/server.go`, `trainjob_types.go`, `docs/user-guides/trainjob-progress.md` |
| K2-64 | Status credentials | Let only the Pods of a job update its status. | The plugin adds env `KUBEFLOW_TRAINER_SERVER_URL`, `KUBEFLOW_TRAINER_SERVER_CA_CERT`, `KUBEFLOW_TRAINER_SERVER_TOKEN`. It mounts a projected service account token (1 hour, audience specific to the job) and the CA at `/var/run/secrets/kubeflow/trainer`. The server checks the token with TokenReview and checks the namespace. | preview | T: `plugins/trainjobstatus/trainjobstatus.go`, `pkg/statusserver/auth.go` |
| K2-65 | SDK status helper | Report progress from a training loop with one call. | `update_trainjob_status(progress_percent, estimated_remaining_seconds, metrics)`. It sends 1 update each 5 seconds at most, keeps the token for a short time, and does not raise errors. Outside a TrainJob it returns False. | beta | S: `kubeflow/trainer/backends/kubernetes/utils.py` |
| K2-66 | Logs | Read or follow the logs of one step. | SDK `get_job_logs(name, step="node-0", follow=False)` reads Pod logs through the API server. There is no log store, so logs go away with the Pods. | beta | S: `kubeflow/trainer/api/trainer_client.py`, `kubeflow/trainer/constants/constants.py` |
| K2-67 | Events | Find why a job does not start. | SDK `get_job_events(name)` returns Kubernetes events of the job and its Pods. The controller writes a Warning event `TrainJobResourcesCreationFailed` when a reconcile fails. | beta | S: `trainer_client.py`; T: `trainjob_controller.go` |
| K2-68 | Controller metrics | Monitor the controller with Prometheus. | controller-runtime metrics on `:8443` (HTTPS), with optional RBAC authorization. An overlay adds a `ServiceMonitor`. Training metrics are not on this endpoint (issue 4214). | GA | T: `pkg/metrics/setup.go`, `manifests/overlays/prometheus/README.md` |
| K2-69 | Runtime package list | See the Python packages and GPUs of a runtime. | SDK `get_runtime_packages(runtime)` prints the installed packages and GPU data of the runtime image. I did not read the implementation. | beta | S: `trainer_client.py` |
| K2-70 | Trainer UI and job history | See jobs in a web page after their Pods are gone. | Not present. The roadmap has "Kubeflow Trainer UI and TrainJob History Server" (issue 2648). | absent (planned) | T: `ROADMAP.md` |

### 3.8 Trainer: OptimizationJob (hyperparameter optimization)

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K2-71 | OptimizationJob resource | Search hyperparameters across TrainJob trials with one object. | Spec: `objectives` (exactly 1), `searchAlgorithm` (`random` or `grid`), `parameters` (1 to 100), `numTrials` (1 to 100), `parallelTrials` (1 to 100, not more than `numTrials`), `trainJobTemplate`. The spec is immutable. Conditions: `Created`, `Complete`, `Failed`. Gates: `OptimizationJob` and `TrainJobStatus`. | preview (v2.4) | T: `pkg/apis/trainer/v1alpha1/optimizationjob_types.go`, `pkg/features/features.go` |
| K2-72 | Search spaces | Define the range of each parameter. | One of `uniform{min, max, type}`, `logUniform{min, max, type}` (min more than 0), `categorical{choices}` (100 maximum). `type` is `Float` or `Int`. Numbers are decimal strings. | preview | T: `optimizationjob_types.go` |
| K2-73 | Trial as a TrainJob | Each trial runs with the full runtime and distributed setup. | The controller copies `trainJobTemplate`, gives a random name suffix, and adds env `KUBEFLOW_TRAINER_OPT_<parameter>` to the trainer. Label `trainer.kubeflow.org/optimization-job` marks the trials. | preview | T: `pkg/controller/optimizationjob_controller.go` (`constructTrainJob`) |
| K2-74 | Suggestion service | Get the next parameter sets. | A Deployment and Service `<job>-search-algorithm` with the Katib Optuna image. The controller sends the trial history and calls `GetSuggestions` (Katib gRPC API) on port 6789. The controller deletes the service when the job ends. | preview | T: `optimizationjob_controller.go`, `pkg/constants/constants.go`, `docs/user-guides/optimizationjob.md` |
| K2-75 | Objective metric from job status | Report the objective with no sidecar and no database. | The controller reads the metric with the objective name from `TrainJob.status.trainerStatus.metrics` of each completed trial. The value must be a finite number. | preview | T: `pkg/util/optimizationjob/optimizationjob.go`, `docs/user-guides/optimizationjob.md` |
| K2-76 | Best result | Get the best trial and its parameters. | `status.result{trainJobName, parameters[]}`. The controller calculates it again at each reconcile from the successful trials. | preview | T: `optimizationjob_types.go`, `optimizationjob_controller.go` |
| K2-77 | Failure rule | Know when a search stops. | One failed trial, or one completed trial with no valid objective metric, makes the whole job `Failed`. `grid` gives reason `UnsupportedSearchAlgorithm`. | preview | T: `optimizationjob_controller.go` |

### 3.9 Kubeflow SDK

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K2-78 | TrainerClient | Manage training jobs from Python or a notebook. | Methods: `list_runtimes`, `get_runtime`, `get_runtime_packages`, `train`, `list_jobs`, `get_job`, `get_job_logs`, `get_job_events`, `wait_for_job_status`, `delete_job`. The backend comes from the config class: `KubernetesBackendConfig` (default), `LocalProcessBackendConfig`, `ContainerBackendConfig`. | beta | S: `kubeflow/trainer/api/trainer_client.py` |
| K2-79 | Python function to job | Run a local function on the cluster with no image build. | `CustomTrainer(func, func_args, ...)`. The SDK gets the source with `inspect.getsource`, adds a call `func(**func_args)`, and puts the text in the container command as a bash here-document. The entry point is `python`, `torchrun` or `mpirun`. | beta | S: `kubeflow/trainer/backends/kubernetes/utils.py` (`get_command_using_train_func`), `kubeflow/trainer/constants/constants.py` |
| K2-80 | Dependency install at start | Add Python packages with no new image. | `packages_to_install` and `pip_index_urls`. The command runs `pip install --user` first, then a system-wide install. On failure it prints `pip_install.log` and exits with code 1. | beta | S: `kubernetes/utils.py` (`get_script_for_python_packages`) |
| K2-81 | Custom image trainer | Run a ready image as the training step. | `CustomTrainerContainer(image, num_nodes, resources_per_node, env)`. | beta | S: `kubeflow/trainer/types/types.py` |
| K2-82 | Job options | Set name, labels, annotations, command, args, deadline and runtime patches. | Option classes in `kubeflow.trainer.options`: `Name`, `Labels`, `Annotations`, `TrainerCommand`, `TrainerArgs`, `ActiveDeadlineSeconds`, `RuntimePatch` and its nested patch classes. Each option checks its backend. | beta | S: `kubeflow/trainer/options/` |
| K2-83 | Job status and wait | Block until a job gets to a state. | The SDK shows `Created`, `Running`, `Complete`, `Failed`. `Running` means that all node Pods run or succeeded. `wait_for_job_status` polls (default: 600 s timeout, 2 s interval) and can call callbacks. Default job name: 1 random letter and 11 hex characters. | beta | S: `kubeflow/trainer/backends/kubernetes/backend.py`, `constants/constants.py` |
| K2-84 | Local process backend | Run a job on the local computer with no containers. | The backend makes a virtual environment, installs packages with pip, writes the function to a file, and starts `torchrun` or `python` as a subprocess. Limits: 1 node, `CustomTrainer` only, 1 runtime (`torch-distributed`), no events. | beta | S: `kubeflow/trainer/backends/localprocess/`; T: `docs/user-guides/local-execution/overview.md` |
| K2-85 | Container backend (Docker or Podman) | Run a multi-node job on one computer. | One container for each node on a network made for the job. The command is `torchrun --nnodes --node-rank --rdzv-backend=static` (or `python`). Initializers run as containers first. Runtime definitions come from `github://kubeflow/trainer`, HTTPS or files. No events. GPU support is an open issue (159). | beta | S: `kubeflow/trainer/backends/container/backend.py`, `container/types.py` |
| K2-86 | OptimizerClient | Start a hyperparameter search from Python. | Methods: `optimize`, `list_jobs`, `get_job`, `get_job_logs`, `get_best_results`, `wait_for_job_status`, `delete_job`, `get_job_events`. `optimize` creates a Katib `Experiment` (`kubeflow.org/v1beta1`) whose trial is a TrainJob. Helpers: `Search.uniform`, `Search.loguniform`, `Search.choice`; `GridSearch`, `RandomSearch`; `TrialConfig(num_trials=10, parallel_trials=1, max_failed_trials)`. Kubernetes backend only. | beta | S: `kubeflow/optimizer/api/optimizer_client.py`, `optimizer/backends/kubernetes/backend.py`, `optimizer/types/` |
| K2-87 | SparkClient | Start Spark Connect sessions and batch Spark jobs. | Methods: `connect`, `list_sessions`, `get_session`, `delete_session`, `get_session_logs`, `submit_job`, `get_job`, `list_jobs`, `delete_job`, `wait_for_job_status`, `get_job_logs`. Types: `FuncJob`, `FileJob`, `Driver`, `Executor`. It needs the Spark Operator. | beta | S: `kubeflow/spark/api/spark_client.py`, `kubeflow/spark/__init__.py` |
| K2-88 | ModelRegistryClient | Register and read models, versions and artifacts. | Methods: `register_model`, `update_model`, `update_model_version`, `update_model_artifact`, `get_model`, `get_model_version`, `get_model_artifact`, `list_models`, `list_model_versions`. `upload_artifact` writes to S3 or an OCI registry. | beta | S: `kubeflow/hub/api/model_registry_client.py`, `kubeflow/hub/storage.py` |
| K2-89 | PipelinesClient | Use Kubeflow Pipelines from the same package. | A re-export of `kfp.kubeflow_client` and the KFP modules `dsl`, `compiler`, `components`, `kubernetes`. | beta | S: `kubeflow/pipelines/__init__.py` |
| K2-90 | MCP server | Let an AI agent manage training jobs. | A different project (`kubeflow/mcp-server`, package `kubeflow-mcp`) on top of `TrainerClient`. The SDK docs say that it has 23 tools. | unknown | S: `docs/source/mcp-server/index.rst` |
| K2-91 | Planned SDK items | Know the direction. | Roadmap 2026: OpenTelemetry (164), MLflow experiment tracking (63), workspace snapshot (48), multi-cluster jobs (23), local execution for OptimizerClient (153), Feast (239), one authentication mechanism (281), structured logs (85). | absent (planned) | S: `ROADMAP.md` |

### 3.10 MPI Operator

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K2-92 | MPIJob resource | Run an MPI program on a launcher and N workers. | `kubeflow.org/v2beta1`. Spec: `slotsPerWorker`, `runLauncherAsWorker`, `runPolicy`, `mpiReplicaSpecs{Launcher, Worker}`, `sshAuthMountPath`, `launcherCreationPolicy`, `mpiImplementation`. Conditions: `Created`, `Running`, `Restarting`, `Succeeded`, `Suspended`, `Failed`. | beta | M: `pkg/apis/kubeflow/v2beta1/types.go` |
| K2-93 | Launcher and worker mechanics | `mpirun` on the launcher starts processes on the workers through SSH. | The controller creates a ConfigMap (`hostfile`, `discover_hosts.sh`) mounted at `/etc/mpi`, an SSH key Secret, a headless Service, worker Pods and a launcher batch Job. Prometheus counters: `mpi_operator_jobs_created_total`, `mpi_operator_jobs_successful_total`, `mpi_operator_jobs_failed_total`. | beta | M: `pkg/controller/mpi_job_controller.go` |
| K2-94 | Run policy | Control cleanup, deadline, retries and suspend. | `runPolicy{cleanPodPolicy (All, Running, None), ttlSecondsAfterFinished, activeDeadlineSeconds, backoffLimit, schedulingPolicy, suspend, managedBy}`. | beta | M: `types.go` |
| K2-95 | MPI implementations | Use OpenMPI, Intel MPI or MPICH. | `mpiImplementation` enum: `OpenMPI` (default), `Intel`, `MPICH`. Slot env: `OMPI_MCA_orte_set_default_slots` or `I_MPI_PERHOST`. | beta | M: `types.go`, `mpi_job_controller.go` |
| K2-96 | Host discovery for elastic jobs | Let Elastic Horovod see the current workers. | The controller writes `discover_hosts.sh` in the ConfigMap again from the list of worker Pods that run. | beta | M: `mpi_job_controller.go` (`updateDiscoverHostsInConfigMap`) |
| K2-97 | Launcher creation policy | Prevent launcher failures before the workers are ready. | `launcherCreationPolicy`: `AtStartup` (default) or `WaitForWorkersReady`. | beta | M: `types.go` |
| K2-98 | Replica restart policy | Restart a replica by exit code. | `restartPolicy`: `Always`, `OnFailure`, `Never`, `ExitCode`. With `ExitCode`, codes 1 to 127 are permanent and 128 to 255 can retry. | beta | M: `types.go` |
| K2-99 | Gang scheduling policy | Use Volcano or scheduler-plugins with an MPIJob. | `schedulingPolicy{minAvailable, queue, minResources, priorityClass, scheduleTimeoutSeconds}` becomes a PodGroup. | beta | M: `types.go`, `mpi_job_controller.go` (`getOrCreatePodGroups`) |

### 3.11 Arena

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K2-100 | Training commands | Submit and manage training jobs from a shell. | `arena submit` with subcommands `tfjob`, `mpijob`, `pytorchjob`, `horovodjob`, `etjob`, `volcanojob`, `sparkjob`, `deepspeedjob`, `rayjob`. Other commands: `list`, `get`, `logs`, `logviewer`, `attach`, `delete`, `prune`, `scalein`, `scaleout`, `top node`, `top job`. | GA (v1) | A: `pkg/commands/root.go`, `pkg/commands/training/`, `pkg/commands/top/` |
| K2-101 | Serving commands | Deploy and manage model servers. | `arena serve` with subcommands `tensorflow`, `tensorrt`, `triton`, `custom`, `kfserving`, `kserve`, `seldon`, `distributed`. Also `update`, `traffic-split`, `list`, `get`, `logs`, `attach`, `delete`. | GA (v1) | A: `pkg/commands/serving/` |
| K2-102 | Other commands and version 2 | Manage cron jobs, data volumes, evaluation jobs and models. | Commands: `cron`, `data`, `evaluate`, `model`, `llm`, `whoami`, `version`, `completion`. A rewrite (v2.0.0-rc.0) is on branch `develop-v2`. Its release notes name an "agent-native CLI". I did not read that branch. | GA (v1); preview (v2) | A: `pkg/commands/root.go`; GitHub release `v2.0.0-rc.0` |

### 3.12 Katib (deprecated)

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K2-103 | Experiment resource | Define one tuning run. | `kubeflow.org/v1beta1`. Spec: `parameters`, `objective`, `algorithm`, `earlyStopping`, `trialTemplate`, `parallelTrialCount`, `maxTrialCount`, `maxFailedTrialCount`, `metricsCollectorSpec`, `nasConfig`, `resumePolicy`. Conditions: `Created`, `Running`, `Restarting`, `Succeeded`, `Failed`. | deprecated | K: `pkg/apis/controller/experiments/v1beta1/experiment_types.go`, `README.md` |
| K2-104 | Parameter types and distributions | Describe the search space. | Types: `double`, `int`, `discrete`, `categorical`. `feasibleSpace{min, max, list, step, distribution}`. Distributions: `uniform`, `logUniform`, `normal`, `logNormal`. | deprecated | K: `experiment_types.go` |
| K2-105 | Objective and metric strategies | Say what to optimize and how to reduce a metric series to one value. | `objective{type (minimize or maximize), goal, objectiveMetricName, additionalMetricNames, metricStrategies}`. A strategy is `min`, `max` or `latest`. Each trial observation holds `min`, `max` and `latest` for each metric. | deprecated | K: `pkg/apis/controller/common/v1beta1/common_types.go`, `experiment_defaults.go` |
| K2-106 | Budget and parallelism controls | Limit the cost of a search. | `parallelTrialCount` (default 3), `maxTrialCount`, `maxFailedTrialCount`, optional `goal`. A user can change the three counts while the experiment runs. | deprecated | K: `experiment_types.go`, `constants.go`; W: `katib/user-guides/resume-experiment.md` |
| K2-107 | Suggestion resource and service | Hold the algorithm state for one experiment. | One `Suggestion` object for each experiment: `spec.requests`, `status.suggestions[]`. The controller starts a Deployment and a Service and calls `GetSuggestions` and `ValidateAlgorithmSettings` with gRPC. | deprecated | K: `pkg/apis/controller/suggestions/v1beta1/suggestion_types.go`, `pkg/apis/manager/v1beta1/api.proto` |
| K2-108 | Trial resource | Run one parameter set. | `spec{parameterAssignments, runSpec, earlyStoppingRules, metricsCollector, ...}`. Condition types: `Created`, `Running`, `Succeeded`, `Killed`, `Failed`, `MetricsUnavailable`, `EarlyStopped`. `status.observation` holds the metrics. | deprecated | K: `pkg/apis/controller/trials/v1beta1/trial_types.go` |
| K2-109 | Trial template | Use any Kubernetes job kind as the worker. | `trialSpec` (inline object) or a ConfigMap. Katib replaces `${trialParameters.<name>}`. `successCondition` and `failureCondition` are GJSON expressions on the worker status. Default kinds: `Job`, `TFJob`, `PyTorchJob`, `MPIJob`, `XGBoostJob`. Examples exist for Tekton and Argo. | deprecated | K: `experiment_types.go`, `manifests/v1beta1/installs/katib-external-db/katib-config.yaml`; W: `katib/user-guides/trial-template.md` |
| K2-110 | Algorithm: grid | Try all combinations of discrete values. | Name `grid`. Uses Optuna. Setting: `random_state`. | deprecated | W: `katib/user-guides/hp-tuning/configure-algorithm.md`; K: `katib-config.yaml` |
| K2-111 | Algorithm: random | Sample at random. | Name `random`. Default image is Hyperopt; Goptuna and Optuna can also do it. Setting: `random_state`. | deprecated | same |
| K2-112 | Algorithm: Bayesian optimization | Model the objective with a Gaussian process. | Name `bayesianoptimization`. Uses scikit-optimize. Settings: `base_estimator` (GP, RF, ET, GBRT), `n_initial_points` (10), `acq_func` (`gp_hedge`), `acq_optimizer` (`auto`), `random_state`. | deprecated | same |
| K2-113 | Algorithm: Hyperband | Give more resources to good configurations and stop the others early. | Name `hyperband`. It has its own image. I did not read its settings. | deprecated | same |
| K2-114 | Algorithm: TPE | Tree of Parzen Estimators. | Name `tpe`. Hyperopt, Goptuna or Optuna. Settings: `n_EI_candidates`, `random_state`, `gamma`, `prior_weight`. | deprecated | same |
| K2-115 | Algorithm: multivariate TPE | TPE that models dependencies between parameters. | Name `multivariate-tpe`. Optuna. Settings: `n_ei_candidates`, `random_state`, `n_startup_trials`. | deprecated | same |
| K2-116 | Algorithm: CMA-ES | Evolution strategy for continuous spaces. | Name `cmaes`. Goptuna (default image) or Optuna. Settings: `random_state`, `sigma`, `restart_strategy` (`none`, `ipop`, `bipop`). | deprecated | same |
| K2-117 | Algorithm: Sobol | Quasi-random low-discrepancy sequence. | Name `sobol`. Goptuna. | deprecated | same |
| K2-118 | Algorithm: Population Based Training | Evolve a population of trials that copy checkpoints. | Name `pbt`. It needs a ReadWriteMany volume and `resumePolicy: FromVolume`. Settings: `suggestion_trial_dir`, `n_population`, `resample_probability`, `truncation_threshold`. | deprecated | same |
| K2-119 | Custom algorithm | Add a search algorithm. | Write a gRPC server for service `Suggestion` on port 6789, build an image, and add `{algorithmName, image}` to `KatibConfig.runtime.suggestions`. | deprecated | W: `configure-algorithm.md`; K: `api.proto` |
| K2-120 | Early stopping: median stop | Stop a weak trial before it completes. | `earlyStopping{algorithmName: medianstop, algorithmSettings}`. Settings: `min_trials_required` (default 3), `start_step` (default 4). The service returns rules `{name, value, comparison, startStep}` for each trial. Works only with the `StdOut` and `File` collectors. | deprecated | W: `katib/user-guides/early-stopping.md`; K: `common_types.go`, `api.proto`, `pkg/earlystopping/v1beta1/medianstop/service.py` |
| K2-121 | Pull metrics collectors | Collect metrics with no change to the training code. | Kinds: `StdOut` (default), `File` (TEXT or JSON), `TensorFlowEvent`, `PrometheusMetric`, `Custom`. A webhook adds a sidecar to Pods in namespaces with label `katib.kubeflow.org/metrics-collector-injection: enabled`. The sidecar parses lines with regular expressions and reports to the DB manager. | deprecated | W: `katib/user-guides/metrics-collector.md`; K: `common_types.go`, `pkg/webhook/v1beta1/pod/utils.go` |
| K2-122 | Push metrics collector | Report metrics from the training code. | Kind `Push`. The code calls `katib.report_metrics({...})`, which sends a gRPC request to the DB manager. No sidecar. | deprecated | W: `metrics-collector.md` |
| K2-123 | Metrics store | Keep the full series of each metric for each trial. | gRPC service `DBManager`: `ReportObservationLog`, `GetObservationLog`, `DeleteObservationLog`. SQL table `observation_logs(trial_name, id, time, metric_name, value)` in MySQL or Postgres. | deprecated | K: `api.proto`, `pkg/db/v1beta1/mysql/init.go` |
| K2-124 | Neural architecture search | Search the structure of a network. | Algorithms `enas` and `darts`. `nasConfig{graphConfig{numLayers, inputSizes, outputSizes}, operations[]}`. The docs call NAS alpha with limited support. | deprecated (was alpha) | K: `experiment_types.go`, `katib-config.yaml`; W: `katib/reference/architecture.md` |
| K2-125 | Resume policies | Start a completed experiment again with a larger budget. | `resumePolicy`: `Never` (default; the suggestion service is deleted), `LongRunning` (the service stays), `FromVolume` (a PVC keeps the suggestion data). | deprecated | K: `experiment_types.go`, `constants.go`; W: `resume-experiment.md` |
| K2-126 | Katib UI | Create experiments and compare trials in a browser. | Pages: create from a form or from YAML, experiment view with a graph of trials, trial view with a metrics graph. | deprecated | W: `katib/user-guides/katib-ui.md` |
| K2-127 | Katib Python SDK | Manage experiments from Python. | `KatibClient`: `create_experiment`, `tune`, `get_experiment`, `list_experiments`, `get_experiment_conditions`, `wait_for_experiment_condition`, `edit_experiment_budget`, `delete_experiment`, `get_suggestion`, `list_suggestions`, `get_trial`, `list_trials`, `get_success_trial_details`, `get_optimal_hyperparameters`, `get_trial_metrics`, `get_job_logs`. Search helpers: `double`, `int`, `categorical`. | deprecated | K: `sdk/python/v1beta1/kubeflow/katib/api/katib_client.py`, `search.py` |
| K2-128 | LLM hyperparameter tuning | Tune a Hugging Face fine-tune from one call. | `tune()` accepts `model_provider_parameters`, `dataset_provider_parameters`, `trainer_parameters` and `storage_config` (a PVC). | deprecated | K: `katib_client.py`; W: `katib/user-guides/llm-hp-optimization.md` |

### 3.13 Legacy v1 operators

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| K2-129 | Training Operator v1 jobs | Run `TFJob`, `PyTorchJob`, `XGBoostJob`, `MPIJob`, `PaddleJob`, `JAXJob`. | One CRD for each framework in `kubeflow.org/v1`, with replica specs (for example `Master`, `Worker`). The docs are in a "Legacy v1" section with a warning and a link to the migration guide. I did not find an end-of-support date. | deprecated (legacy docs only) | T: `docs/legacy-v1/index.md`, `docs/operator-guides/migration.md` |

## 4. User-facing surface

### 4.1 API resources

- `trainer.kubeflow.org/v1alpha1`: `TrainJob` (namespaced, status subresource), `TrainingRuntime` (namespaced), `ClusterTrainingRuntime` (cluster), `OptimizationJob` (namespaced, status subresource). Operations: the standard Kubernetes verbs.
- `kubeflow.org/v2beta1`: `MPIJob`.
- `kubeflow.org/v1beta1`: `Experiment`, `Suggestion`, `Trial` (Katib).
- `config.kubeflow.org/v1beta1`: `KatibConfig` (a config file, not a served resource).
- Trainer controller `Configuration` file: `webhook`, `leaderElection`, `metrics`, `health`, `controller`, `certManagement`, `clientConnection`, `statusServer`, `featureGates`, `tls`.
- Generated Python models: package `kubeflow-trainer-api` (T: `api/python_api/`), OpenAPI spec (T: `api/openapi-spec/`).

### 4.2 HTTP and gRPC

- Trainer status server: `POST /apis/trainer.kubeflow.org/v1alpha1/namespaces/{namespace}/trainjobs/{name}/status`. Bearer token. Replies: 200 with the parsed payload; 403; 404; 413; 422; 500 as a Kubernetes `Status` object.
- Katib gRPC (`api.v1.beta1`):
  - `Suggestion`: `GetSuggestions`, `ValidateAlgorithmSettings`.
  - `EarlyStopping`: `GetEarlyStoppingRules`, `SetTrialStatus`, `ValidateEarlyStoppingSettings`.
  - `DBManager`: `ReportObservationLog`, `GetObservationLog`, `DeleteObservationLog`.

### 4.3 Contract for code in a training container

- PyTorch: `PET_NNODES`, `PET_NPROC_PER_NODE`, `PET_NODE_RANK`, `PET_MASTER_ADDR`, `PET_MASTER_PORT`. Port 29500.
- OpenMPI: `OMPI_MCA_orte_default_hostfile`, `OMPI_MCA_orte_keep_fqdn_hostnames`, `OMPI_MCA_orte_set_default_slots`, `OMPI_MCA_plm_rsh_args`; `PRTE_MCA_prte_default_hostfile`, `PRTE_MCA_prte_keep_fqdn_hostnames`, `PRTE_MCA_prte_set_default_slots`, `PRTE_MCA_plm_ssh_args`. Files: `/etc/mpi/hostfile`, SSH keys in `sshAuthMountPath`.
- JAX: `JAX_NUM_PROCESSES`, `JAX_PROCESS_ID`, `JAX_COORDINATOR_ADDRESS`.
- XGBoost: `DMLC_TRACKER_URI`, `DMLC_TRACKER_PORT`, `DMLC_TASK_ID`, `DMLC_NUM_WORKER`.
- Status: `KUBEFLOW_TRAINER_SERVER_URL`, `KUBEFLOW_TRAINER_SERVER_CA_CERT`, `KUBEFLOW_TRAINER_SERVER_TOKEN`.
- Hyperparameters: `KUBEFLOW_TRAINER_OPT_<name>` (OptimizationJob); `${trialParameters.<name>}` text replacement (Katib).
- Initializers: `STORAGE_URI`; paths `/workspace/dataset` and `/workspace/model`.
- Reserved env names: a TrainJob that sets a `PET_*`, `DMLC_*` or MPI name above is refused.

### 4.4 Labels and annotations

- `trainer.kubeflow.org/trainjob-ancestor-step`, `trainer.kubeflow.org/framework`, `trainer.kubeflow.org/support`, `trainer.kubeflow.org/webhook-validation`.
- `trainer.kubeflow.org/optimization-job`, `trainer.kubeflow.org/optimization-job-component`.
- `kueue.x-k8s.io/queue-name`, `kueue.x-k8s.io/priority-class`, `scheduling.volcano.sh/queue-name`.
- Pod selectors that the SDK uses: `jobset.sigs.k8s.io/jobset-name`, `jobset.sigs.k8s.io/replicatedjob-name`, `batch.kubernetes.io/job-completion-index`.
- Katib: `katib.kubeflow.org/metrics-collector-injection`, `katib.kubeflow.org/experiment`, `katib.kubeflow.org/component: trial-templates`.

### 4.5 SDK entry points (`pip install kubeflow`)

- `kubeflow.trainer`: `TrainerClient`; `CustomTrainer`, `CustomTrainerContainer`, `BuiltinTrainer`, `TorchTuneConfig`, `LoraConfig`, `TorchTuneInstructDataset`; `Initializer`, `HuggingFaceDatasetInitializer`, `S3DatasetInitializer`, `DataCacheInitializer`, `HuggingFaceModelInitializer`, `S3ModelInitializer`; `TrainJobTemplate`; `KubernetesBackendConfig`, `LocalProcessBackendConfig`, `ContainerBackendConfig`, `TrainingRuntimeSource`; `update_trainjob_status`, `get_tpu_num_nodes`; `DATASET_PATH`, `MODEL_PATH`.
- `kubeflow.trainer.options`: `Name`, `Labels`, `Annotations`, `TrainerCommand`, `TrainerArgs`, `ActiveDeadlineSeconds`, `RuntimePatch`, `TrainingRuntimeSpecPatch`, `JobSetTemplatePatch`, `JobSetSpecPatch`, `ReplicatedJobPatch`, `JobTemplatePatch`, `JobSpecPatch`, `PodTemplatePatch`, `PodSpecPatch`, `ContainerPatch`.
- `kubeflow.optimizer`: `OptimizerClient`, `Search`, `TrialConfig`, `Objective`, `Direction`, `GridSearch`, `RandomSearch`, `Result`, `Trial`, `OptimizationJob`.
- `kubeflow.spark`: `SparkClient` and its types and options.
- `kubeflow.hub`: `ModelRegistryClient`.
- `kubeflow.pipelines`: `PipelinesClient`, `dsl`, `compiler`, `components`, `kubernetes`.
- Environment variables that the SDK reads: `DEFAULT_PIP_INDEX_URLS`, `DEFAULT_TRAINING_RUNTIME`, `DEFAULT_MPI_USER_HOME`.

### 4.6 CLI

- Trainer, MPI Operator and Katib have no CLI of their own. Users use `kubectl` or the SDK.
- Install: Helm chart `oci://ghcr.io/kubeflow/charts/kubeflow-trainer` (values such as `runtimes.defaultEnabled`, `dataCache.enabled`, `manager.config.featureGates.*`, `manager.config.statusServer.qps`), or Kustomize overlays `manager`, `runtimes`, `data-cache`, `prometheus`, `kubeflow-platform`.
- Arena v1 root commands: `submit`, `scaleout`, `scalein`, `serve`, `list`, `prune`, `get`, `attach`, `logviewer`, `logs`, `delete`, `top`, `version`, `data`, `cron`, `completion`, `evaluate`, `whoami`, `model`, `llm`.

### 4.7 UI pages

- Trainer: none.
- Katib UI: experiment list, create experiment (form or YAML), experiment detail with a trial graph, trial detail with a metrics graph.

## 5. Semantics that a re-implementation must get right

### 5.1 Merge order: runtime, patches, job

1. Start from the runtime template (from the snapshot if it exists).
2. Apply each `runtimePatches` entry in list order with strategic merge patch. Then put the replicated jobs back in the order of the runtime.
3. Apply the TrainJob fields: `resourcesPerNode`, `resourceClaimsPerNode`, `numNodes`, image, env, command, args.

The source states the precedence: "For a claim of the same name, this field takes precedence over runtimePatches, which take precedence over the runtime template, matching how resourcesPerNode overrides patched requests and limits." (T: `trainjob_types.go`).

A patch cannot set env on the main containers: "These values can't be set for container with the name: `node`, `dataset-initializer`, or `model-initializer`. For those containers the envs can only be set via Trainer or Initializer APIs." A patch must refer to replicated jobs and containers that exist in the runtime.

### 5.2 Order of the plugin phases

The source gives the order (T: `pkg/runtime/core/trainingruntime.go`):

> 1. EnforceMLPolicy, then EnforcePodGroupPolicy, then EnforceScheduling, for the parameters declared in the runtime `.spec.mlPolicy`, `.spec.podGroupPolicy`, and `.spec.scheduling`.
> 2. EnforcePodSpec, for the PodSet concerns enabled outside of MLPolicy and PodGroupPolicy APIs.
> 3. PreBuildSync, which consolidates the Info object with the concrete runtime template.

Then `ComponentBuilder` plugins make the objects. The gang-scheduling phases run after the ML policy phase because the ML policy can change the Pod counts.

### 5.3 What can change after creation

- Immutable (CEL rule "field is immutable"): `runtimeRef`, `initializer`, `trainer`, `activeDeadlineSeconds`, `managedBy`, and each `runtimePatches[].manager`.
- `suspend` can change at all times.
- `runtimePatches` can change only around a suspension: "RuntimePatches can only be modified when the TrainJob is suspended before or after the update". Also: "RuntimePatches cannot be modified when the JobSet's ReplicatedJob %s is still active" (T: `plugins/jobset/jobset.go`).
- In a patch, these Pod fields are immutable after they are set: `schedulerName`, `serviceAccountName`, `volumes`, `resourceClaims`, `initContainers`, `containers`, `imagePullSecrets`, `securityContext`, `terminationGracePeriodSeconds`. These fields can change: `nodeSelector`, `affinity`, `tolerations`, `schedulingGates` (T: `trainjob_types.go`, `PodSpecPatch`).
- The controller does not touch a JobSet that runs: "Do not update the JobSet if it already exists and is not suspended" (same file). So spec changes go to the Pods only through a suspend and resume cycle.
- An `OptimizationJob` spec is fully immutable.

### 5.4 Runtime snapshot

"createRuntimeSnapshot creates a ConfigMap containing a YAML-serialized snapshot of the runtime configuration. The ConfigMap is owned by the TrainJob and will be automatically deleted when the TrainJob is deleted." (T: `pkg/runtime/core/snapshot.go`).

- Read order at each reconcile: snapshot first; if it is not found, read the runtime and create the snapshot.
- The controller refuses a snapshot whose owner UID is not the UID of the job, or whose name, group or kind is not equal to `runtimeRef`.
- On create, the webhook validates against the current runtime, because an old snapshot with the same name can remain from a deleted job.

### 5.5 Node counts, names and ranks

- "The PodSet count is the total number of Pods across all replicas of the replicatedJob. The JobSet plugin divides it by replicas to compute per-replica Parallelism/Completions." (T: `trainingruntime.go`). `numNodes` must be divisible by the replicas.
- Pod DNS name: `fmt.Sprintf("%s-%s-%d-%d.%s", trainJob.Name, *rJob.Name, replicaIdx, podIdx, subDomain)` (T: `plugins/jobset/jobset.go`).
- Rank 0 is always `<job>-node-0-0.<job>`. It is the PyTorch master, the JAX coordinator and the XGBoost tracker.
- The rank of a Pod is `metadata.annotations['batch.kubernetes.io/job-completion-index']`.
- Torch and XGBoost require exactly 1 replica of the trainer replicated job. MPI requires 1 replica of `launcher` and of `node`.
- MPI with `runLauncherAsNode`: `*node.Count = max(*trainJob.Spec.Trainer.NumNodes-1, 1)`. The docs note that `numNodes: 1` then behaves like `numNodes: 2`.

### 5.6 Processes for each node (PyTorch)

- Default `PET_NPROC_PER_NODE` is `auto`. An integer `numProcPerNode` on the job overrides it.
- "If no GPU is set in resource, calculate numProcPerNode based on CPU." The value is the CPU request, or the CPU limit if there is no request, with a minimum of 1 (T: `plugins/torch/torch.go`).
- The GPU count comes from the requests, or from the limits if the requests have none.
- XGBoost: "DMLC_NUM_WORKER = numNodes × workersPerNode (where workersPerNode = GPU count or 1)" (T: `trainingruntime_types.go`).

### 5.7 MPI

- Hostfile line format: `fmt.Fprintf(&hostFile, "%s slots=%d\n", e, slots)`, one line for each node Pod (T: `plugins/mpi/mpi.go`).
- The SSH Secret is immutable and the controller creates it only if it is absent. Key type: ECDSA P-521. File modes: private key `0640`, public key and `authorized_keys` `0644`.
- The plugin does not add `mpirun` to the command. The user command must call it. The SDK uses `mpirun --hostfile /etc/mpi/hostfile bash -c ...`.
- The job image goes to launcher and nodes. The nodes keep the runtime command (the SSH server), so a custom image must contain the SSH server configuration that the runtime expects.
- Job env goes to the node containers only with `runLauncherAsNode: true`. Env of the SSH server container does not always get to the MPI processes (open issue 3427).
- Open MPI 5 ignores the `OMPI_MCA_orte_*` keys. The plugin sets the `PRTE_MCA_*` keys too, with `prte_keep_fqdn_hostnames` set to `false`.

### 5.8 Deadline, suspend and status

- "activeDeadlineSeconds specifies the duration in seconds relative to the TrainJob start time (which resets on resume from suspension) that the TrainJob may be active before the system tries to terminate it."
- Start time = the creation timestamp, or the last transition time of condition `Suspended` with status False. The controller does not check the deadline while the job is suspended.
- On expiry the controller deletes the JobSet one time. A failed delete is only in the log (TODO 3833 in the source).
- The API has only three condition types: `Suspended`, `Complete`, `Failed`. `Created` and `Running` exist only in the SDK, which calculates them from the Pods.
- If the JobSet is gone (TTL) and the job is complete, the status plugin keeps the old status.

### 5.9 Gang size

The API comment says: "The number of min members in the PodGroupSpec is always equal to the number of nodes." The code sets `minMember` to the sum of the Pod counts of all PodSets, and `minResources` to the sum of all requests (T: `plugins/coscheduling/coscheduling.go`). So initializer and launcher Pods are in the count. The code is the true behavior.

### 5.10 Status server

- Authorization (T: `pkg/statusserver/auth.go`): the token must pass TokenReview with audience specific to the job, and the service account must be in the namespace of the job.
- `trainerStatus.lastUpdatedTime` is necessary. `metrics` is an atomic list of 256 entries maximum; each name and value is a string of 64 characters maximum.
- "Because each status update replaces the entire `metrics` list, **the objective metric must be present in the trial's final status report**." (T: `docs/user-guides/optimizationjob.md`).
- "Each status update makes two Kubernetes API requests from the status server: a TokenReview to validate the trainer's token, and the TrainJob status update. Both share the status server's client rate limits (5 QPS and a burst of 10 by default)." (T: `docs/user-guides/trainjob-progress.md`).
- The token changes each hour. A client must read the token file again.

### 5.11 OptimizationJob loop

From T: `pkg/controller/optimizationjob_controller.go` and `docs/user-guides/optimizationjob.md`:

1. List the TrainJobs that the OptimizationJob owns. Count active, succeeded and failed trials. A completed trial with no valid objective metric counts as failed.
2. Calculate the best result from the successful trials.
3. If one trial failed, set `Failed` (reasons `TrialFailed`, `ObjectiveMetricMissing`, `ObjectiveMetricInvalid`).
4. Complete when `totalTrials >= optJob.Spec.NumTrials && activeTrials+pendingTrials == 0`.
5. Else make sure that the suggestion service is ready, then create `min(parallelTrials - active, numTrials - total)` trials.

- "Equal objective values are resolved by the older creation timestamp, then by the lexicographically smaller TrainJob name."
- "deleted trials no longer count toward `numTrials`, so the controller launches replacements".
- The suggestion service holds its state in memory. After a Pod restart it "rejects previously completed trials and the search stalls without being marked `Failed`".
- The controller keeps in-memory "expectations" of trials that it created, so that a slow cache does not cause too many trials.

### 5.12 Katib experiment rules

Completion check order (K: `pkg/controller.v1beta1/experiment/util/status_util.go`), with the source messages:

1. "Experiment has succeeded because Objective goal has reached".
2. "Experiment has failed because max failed count has reached": `failedTrialsCount = TrialsFailed + TrialMetricsUnavailable`, compared with `maxFailedTrialCount`.
3. "Experiment has succeeded because max trial count has reached": `completedTrialsCount` = succeeded + failed + killed + early stopped + metrics unavailable.
4. "Experiment has succeeded because suggestion service has reached the end", when no trial is active.

Other rules:

- Trials to create (K: `experiment_controller.go`, `ReconcileTrials`): the target active count is `min(parallelTrialCount, maxTrialCount - completedCount)`. There, `completedCount` does not include metrics-unavailable trials. If more trials are active than `parallelTrialCount`, the controller deletes trials.
- Goal test: for minimize, `bestTrialValue <= goal`; for maximize, `bestTrialValue >= goal`.
- Default metric strategy (K: `experiment_defaults.go`): `min` for a minimize objective, `max` for a maximize objective. The additional metrics get the same strategy as the objective type.
- A trial whose job succeeds but has no objective metric gets condition `MetricsUnavailable`.
- Default success and failure conditions for a TrainJob worker: `status.conditions.#(type=="Complete")#|#(status=="True")#` and `status.conditions.#(type=="Failed")#|#(status=="True")#`.
- Default primary Pod labels for a TrainJob worker: `jobset.sigs.k8s.io/replicatedjob-name: node` and `batch.kubernetes.io/job-completion-index: "0"`. So Katib collects metrics only from rank 0.

### 5.13 Katib ask-and-tell protocol

- `GetSuggestionsRequest{experiment, trials, current_request_number, total_request_number}`. `trials` holds "All completed trials owned by the experiment."
- `GetSuggestionsReply{parameter_assignments[]{assignments, trial_name, labels}, algorithm, early_stopping_rules}`. The returned algorithm settings replace the settings of the experiment.
- The algorithm service is stateless in the contract, because each request holds the full history. Some implementations keep state (PBT on a volume; Optuna in memory).

### 5.14 Katib metrics format

- Default line format for `StdOut` and `File` (TEXT):

```
([\w|-]+)\s*=\s*([+-]?\d*(\.\d+)?([Ee][+-]?\d+)?)
```

- "The first matched expression is taken as the metric name. The second matched expression is taken as the metric value."
- JSON file lines must have key `timestamp`. Early stopping needs lines with a timestamp.
- Median stop: "The median stopping rule stops a pending Trial `X` at step `S` if the Trial's best objective value by step `S` is worse than the median value of the running averages of all completed Trials objectives reported up to step `S`."

### 5.15 SDK: how a function becomes a command

The template (S: `kubeflow/trainer/constants/constants.py`):

```
read -r -d '' SCRIPT << EOM\n
{func_code}
EOM
printf "%s" \"$SCRIPT\" > \"{func_file}\"
__ENTRYPOINT__ \"{func_file}\"
```

- `func_code` is `inspect.getsource(func)`, with the indent removed, plus the call line `f"{train_func.__name__}(**{train_func_parameters})"`.
- So the function must contain its imports and helpers. The arguments must have a Python literal form. The SDK sends no other local file.
- The CRD limits each command item to 1,048,576 characters, so that is the limit of the function text.
- `__ENTRYPOINT__` is `python`, `torchrun`, or the `mpirun` prefix. The runtime framework decides it.
- With MPI, the file goes to `/home/mpiuser/<file>.py`.
- OptimizerClient with Katib: each search parameter becomes a function argument with the text value `${trialParameters.<name>}`, which Katib replaces.

### 5.16 MPI Operator

- Suspend: "If a MPIJob is suspended after creation (i.e. the flag goes from false to true), the MPIJob controller will delete all active Pods and PodGroups associated with this MPIJob. Also, it will suspend the Launcher Job. Users must design their workload to gracefully handle this. Suspending a Job will reset the StartTime field of the MPIJob."
- Exit codes with `restartPolicy: ExitCode`: "1-127: permanent error, do not restart." and "128-255: retryable error, will restart the pod."
- `cleanPodPolicy` "Defaults to None". `ttlSecondsAfterFinished` "Default to infinite."

## 6. Pain points

Reaction counts are thumbs-up counts on 2026-11-24.

### 6.1 Trainer (github.com/kubeflow/trainer/issues/N)

- Elastic PyTorch is absent: [2903](https://github.com/kubeflow/trainer/issues/2903) (+9).
- No transparent checkpoint and restore for GPU jobs: [2777](https://github.com/kubeflow/trainer/issues/2777) (+8). No model exporter for checkpoints: [2245](https://github.com/kubeflow/trainer/issues/2245).
- Users must set GPU requests by hand: [3328](https://github.com/kubeflow/trainer/issues/3328) (+8).
- The API is not v1: [4466](https://github.com/kubeflow/trainer/issues/4466) (+6). Its list of open items names the ancestor label merge, heterogeneous worker groups, elastic node counts and incomplete immutability.
- Post-training methods such as GRPO do not fit the current runtimes: [3508](https://github.com/kubeflow/trainer/issues/3508) (+6).
- Built-in trainers are fixed to TorchTune: [2839](https://github.com/kubeflow/trainer/issues/2839) (+5).
- MPI: only OpenMPI ([3712](https://github.com/kubeflow/trainer/issues/3712), +4; [4025](https://github.com/kubeflow/trainer/issues/4025)); only one worker group ([4064](https://github.com/kubeflow/trainer/issues/4064), +4); job env does not get to worker processes ([3427](https://github.com/kubeflow/trainer/issues/3427)).
- Network policy is manual: [3120](https://github.com/kubeflow/trainer/issues/3120) (+3), [3345](https://github.com/kubeflow/trainer/issues/3345).
- A job cannot add an initializer if the runtime has none: [2886](https://github.com/kubeflow/trainer/issues/2886) (+3).
- Plugins cannot be registered from outside the binary: [2750](https://github.com/kubeflow/trainer/issues/2750).
- Bugs: the controller reverts an external JobSet suspension ([4212](https://github.com/kubeflow/trainer/issues/4212)); the data cache reports success after failures ([4261](https://github.com/kubeflow/trainer/issues/4261)).
- Training metrics are not on a Prometheus endpoint: [4214](https://github.com/kubeflow/trainer/issues/4214).

Documented limits:

- TorchTune does not support multi-node fine-tuning (T: `docs/user-guides/builtin-trainer/torchtune.md`). The webhook also refuses LoRA with more than 1 node.
- OptimizationJob: random search only, 1 objective, 100 trials maximum, no tolerance for a failed trial, immutable spec, in-memory suggestion state (T: `docs/user-guides/optimizationjob.md`).
- Completed TrainJobs stay in the cluster until a user deletes them (T: `proposals/2899-resource-timeouts`: "Etcd Bloat").
- The status server uses 2 API calls for each update, with a default limit of 5 QPS for all jobs together.
- Four features are behind alpha gates that are off by default: progress status, DRA, workload-aware scheduling and OptimizationJob (T: `pkg/features/features.go`).

Operational burden: a cluster needs JobSet, a scheduler integration for gangs, a runtime for each framework and image, and SSH-ready images for MPI.

### 6.2 Katib (github.com/kubeflow/katib/issues/N)

- The project is deprecated, and the replacement is alpha with one algorithm. Tracking issue: [trainer 3562](https://github.com/kubeflow/trainer/issues/3562).
- A pipeline cannot be a trial target: [1914](https://github.com/kubeflow/katib/issues/1914) (+13). Data passing with pipelines: [1846](https://github.com/kubeflow/katib/issues/1846) (+10).
- Releases are manual: [2049](https://github.com/kubeflow/katib/issues/2049) (+7). No Arm64 images: [1941](https://github.com/kubeflow/katib/issues/1941) (+5).
- Suggestion Pod resources cannot be set for each run: [1976](https://github.com/kubeflow/katib/issues/1976) (+5).
- Algorithm setting names differ between frameworks: [1627](https://github.com/kubeflow/katib/issues/1627) (+4).
- An experiment stops when the `Suggestion` object gets to the Kubernetes object size limit: [1847](https://github.com/kubeflow/katib/issues/1847) (+4).
- No conditional (hierarchical) parameters: [1864](https://github.com/kubeflow/katib/issues/1864) (+3). No multi-objective optimization: [1549](https://github.com/kubeflow/katib/issues/1549) (+3).
- Sidecar collectors do not use native Kubernetes sidecars: [2181](https://github.com/kubeflow/katib/issues/2181) (+3).
- No export of results to CSV: [1697](https://github.com/kubeflow/katib/issues/1697).

Documented limits:

- Early stopping works only with the `StdOut` and `File` collectors.
- PBT needs a ReadWriteMany volume.
- Pull collectors need a namespace label and a mutation webhook.
- A SQL database is necessary.

### 6.3 MPI Operator (github.com/kubeflow/mpi-operator/issues/N)

- Elastic training: [278](https://github.com/kubeflow/mpi-operator/issues/278) (+3), [410](https://github.com/kubeflow/mpi-operator/issues/410).
- Pods show Running after the MPIJob completes: [297](https://github.com/kubeflow/mpi-operator/issues/297) (+2).
- `WaitForWorkersReady` and a gang scheduler can deadlock: [608](https://github.com/kubeflow/mpi-operator/issues/608).
- Worker Pods stay after an eviction event: [647](https://github.com/kubeflow/mpi-operator/issues/647).
- The top issue (373, +4) is an old tracker for the SSH-based v2 controller.

### 6.4 SDK (github.com/kubeflow/sdk/issues/N)

- No OpenTelemetry: [164](https://github.com/kubeflow/sdk/issues/164) (+8). No structured logs: [85](https://github.com/kubeflow/sdk/issues/85) (+3). No experiment tracking: [63](https://github.com/kubeflow/sdk/issues/63) (+3).
- The SDK sends only one function, not the workspace of the user: [48](https://github.com/kubeflow/sdk/issues/48) (+6).
- No GPU in the container backend: [159](https://github.com/kubeflow/sdk/issues/159) (+4).
- A client starts with no check that the control plane exists: [221](https://github.com/kubeflow/sdk/issues/221) (+4).
- The SDK fails when a TrainJob uses a custom Kubernetes resource: [516](https://github.com/kubeflow/sdk/issues/516) (+3).
- No interactive (connect) API for TrainJobs: [868](https://github.com/kubeflow/sdk/issues/868) (+3).
- `resources_per_node` cannot set different requests and limits: [845](https://github.com/kubeflow/sdk/issues/845).
- Docs have import paths that fail: [875](https://github.com/kubeflow/sdk/issues/875). No tutorial from start to end: [258](https://github.com/kubeflow/sdk/issues/258) (+4).

## 7. For a from-scratch competitor

Context: aither has no Kubernetes. The mechanisms below are what matters, not the Kubernetes objects.

### MUST (a v1 is not credible without it)

- K2-01, K2-03, K2-12, K2-13: a small job request that overrides an administrator template is the core model of the product.
- K2-09, K2-10: users and tools need a small, stable set of job states and step counts.
- K2-06, K2-07: suspend, resume and a deadline are the base for queues and for cost control.
- K2-22, K2-37: PyTorch is the default framework; a stable rank and peer address for each process is necessary.
- K2-24, K2-25, K2-26: MPI start (hostfile, keys, slots) covers DeepSpeed, MLX and HPC code.
- K2-46: restart with a limit after a failure is a basic expectation for long jobs.
- K2-52, K2-54, K2-56: GPU requests, all-or-nothing start and a queue with quotas are necessary on a few shared servers.
- K2-63, K2-65, K2-66: progress, metrics and logs of a job; a log store that outlives the job is an easy win.
- K2-78, K2-79, K2-80, K2-84: a Python function as a job, with package install and a local run, is the main Kubeflow user experience.
- K2-38, K2-39, K2-40: dataset and model download before the GPU step, with credentials.
- K2-71, K2-72, K2-73, K2-75, K2-76: a search over training jobs with a budget, a parallel limit and a best result.
- K2-110, K2-111, K2-114: grid, random and one model-based algorithm (TPE) are the minimum for a credible tuner.

### SHOULD (expected within a year)

- K2-05, K2-62: overrides for one job (placement, volumes) without a new template.
- K2-11: a snapshot of the template makes jobs reproducible.
- K2-48, K2-49, K2-50: TTL cleanup, checkpoints and elastic node counts are the top gaps of Kubeflow; they are a chance to lead.
- K2-16, K2-41: ordered steps with a shared workspace.
- K2-28, K2-30: JAX and XGBoost need only env values once ranks exist.
- K2-43, K2-44: LLM fine-tune from configuration is a visible feature; TorchTune is not the necessary engine.
- K2-58: topology-aware placement matters when servers have fast links between some nodes.
- K2-67, K2-68, K2-70: events, controller metrics and a job history page.
- K2-85, K2-86: a multi-node run on one computer, and a tuner client.
- K2-112, K2-113, K2-116, K2-120: Bayesian optimization, Hyperband, CMA-ES and median stop.
- K2-105, K2-106, K2-125: metric strategies, a budget that can change, and resume of a search.
- K2-121, K2-122, K2-123: metric history for each trial; push is the simple path.
- K2-20, K2-21: a plugin boundary for frameworks, and a plain job with no framework.

### LATER (rare, niche or legacy)

- K2-27, K2-95, K2-31, K2-61: Intel MPI, MPICH, Flux and Slurm are for HPC sites.
- K2-29, K2-34, K2-36: TPU slices, Megatron and a Transformers callback are specific to one vendor or library.
- K2-53, K2-55, K2-57, K2-59, K2-60: these are integrations with Kubernetes schedulers; only the concepts transfer.
- K2-42: the data cache overlaps with the data engine of aither.
- K2-115, K2-117, K2-118, K2-119, K2-124: more algorithms, PBT and NAS have few users.
- K2-126, K2-127, K2-128: Katib UI and SDK are deprecated.
- K2-87, K2-88, K2-89, K2-90: these clients belong to other areas of the platform.
- K2-92 to K2-99: MPIJob as a separate resource; the Trainer plugin shows the smaller design.
- K2-100, K2-101, K2-102: a CLI is useful, but Arena itself has low activity.
- K2-129, K2-35: v1 job kinds and TensorFlow are legacy.
- K2-18, K2-19, K2-23, K2-45: labels, shipped templates and model lists are content, not mechanisms.

## 8. Not verified

- **Release of each master feature.** I did not check which release first has the runtime snapshot, `envInjection`, Flux, or the multi-slice JAX rule.
- **Kueue.** I read one Kueue page. I did not read how topology-aware scheduling or MultiKueue work for a TrainJob, or how Kueue writes `runtimePatches`.
- **KAI Scheduler and Slurm Bridge.** I read only the overview table in the Trainer docs.
- **Flux plugin, workload-aware scheduling plugin, Volcano plugin.** I read the API types, constants and comments. I did not read `flux.go` or the `workloadawarescheduling` code, and only parts of `volcano.go`. The type comments name a gate `TrainJobCompositePodGroup` that `pkg/features/features.go` does not define.
- **DRA guide.** I read only the API types and the webhook.
- **Data cache.** I did not read the Rust source. Arrow, DataFusion, Arrow Flight and Iceberg come from the docs.
- **Finalizer.** A constant `trainer.kubeflow.org/resource-in-use` exists for runtimes. I did not read the runtime controllers.
- **Transformers callback.** `KubeflowTrainerCallback` in `transformers >= 4.57.0` comes from the Trainer docs only.
- **TorchTune upstream.** I did not check the state of the TorchTune project.
- **JobSet behavior.** Restart, startup order, DNS and TTL are functions of JobSet. I read only the schema that Trainer embeds.
- **SDK internals.** I did not read `get_resources_per_node`, `get_runtime_packages`, the Spark, hub and pipelines code, or the `KubernetesBackendConfig` fields. The TPU and NPU resource names are constants that I saw, not a tested path.
- **MCP server.** The count of 23 tools comes from one SDK docs page.
- **Katib.** Not read: the Hyperband settings, the ENAS and DARTS details, the PBT code, the Postgres schema, the UI code. I did not confirm where the early stopping service runs, or how the sidecar stops the training process. The Pod webhook code shows only that it wraps the command, sends output to the metrics file, and writes a `completed` or `early-stopped` mark.
- **Katib deprecation date.** The README has the warning. I did not find the date of the decision or an end-of-support date.
- **Legacy v1 operators.** The docs call them legacy. I did not find a statement about support or removal.
- **Arena.** I listed commands from the `cobra` definitions on `master`. I did not confirm the full command tree of `model`, and I did not read branch `develop-v2`.
- **MPI Operator.** I read the API types and the names of the controller functions, not the full controller.
- **Megatron guide.** I read only its first lines.
- **Trainer config group name.** I did not read the group and version of the `Configuration` file.
- **Issue counts.** The numbers are thumbs-up counts at query time. I read the full text of only two issues (3562 and 4466).
- **Instructions for AI agents in the sources.** `AGENTS.md` and `CLAUDE.md` are in the trainer and sdk repositories. They are written for AI agents. I read only their first six lines and did not follow them.
