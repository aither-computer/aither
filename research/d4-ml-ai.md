# Databricks machine learning and AI (D4)

Research date: 2026-11-24. Sources: Databricks docs (AWS edition, markdown pages), the open-source MLflow repository (v3.18.0, protos on `master`), the Databricks Python SDK (v0.170.0).

## 1. Summary

- The area is the managed ML and AI layer of Databricks: MLflow 3, Feature Store, Model Serving, Unity Gateway, AI Search, Agent Bricks, AI Runtime, AutoML, AI Functions, data profiling.
- The users are data scientists, ML engineers, agent developers, and analysts who call models from SQL.
- Unity Catalog is the center. Models, prompts, features, feature specs, model services, MCP servers and skills are all Unity Catalog securables.
- State in late 2026: the docs put agents and LLMs first. Classic ML (tracking, registry, feature store, serving) is stable and has few changes.
- 2026 had many renames: AI Gateway is Unity Gateway, Vector Search is AI Search, serverless GPU compute is AI Runtime, Lakehouse Monitoring is data profiling.
- 2026 also had many retirements: Foundation Model Fine-tuning (EoL), agents on Model Serving, Knowledge Assistant, Supervisor Agent, AI Playground, external model endpoints, Hyperopt.
- MLflow is open source (`mlflow/mlflow`, 28,954 stars, v3.18.0 of 2026-11-04). All other parts are closed-source cloud services.
- New work in the Feature Store uses declarative Feature Views. Online stores use Lakebase (managed Postgres).

## 2. Architecture

Databricks is a closed-source cloud service. The docs show the parts below, but they do not show the internal storage engines. Items with "(inferred)" come from API names, not from a statement in the docs.

Services and the state that each one owns:

1. **MLflow tracking service** (hosted, one for each workspace). State: experiments, runs, parameters, metrics, tags, logged models, dataset records, traces (experiment store), assessments, scorers, labeling sessions. API: REST under `/mlflow/...`. The open-source proto `mlflow/protos/service.proto` has 148 RPCs. Export: `system.mlflow.*` tables.
2. **Artifact storage.** Cloud object storage. The default path is `dbfs:/databricks/mlflow-tracking/<experiment-id>`. A Unity Catalog volume is the alternative. The client uploads directly with short-lived credentials or presigned URLs (inferred from `databricks_artifacts.proto`).
3. **Unity Catalog model registry.** State: registered models, versions, aliases, tags, lineage, model files in Unity Catalog storage. A model is a subtype of the `FUNCTION` securable.
4. **Trace pipeline.** The MLflow SDK or an OTLP client sends spans. Zerobus Ingest writes them to Delta tables `<prefix>_otel_spans`, `_otel_logs`, `_otel_metrics`, `_otel_annotations`. A SQL warehouse reads them. The fallback is the experiment store.
5. **GenAI monitoring service.** A serverless job for each experiment. It runs serialized scorers on a sample of traces and writes assessments to the traces.
6. **Feature Store.** Metadata is in Unity Catalog (primary key constraints, `Feature` objects, `FeatureSpec`). Databricks creates Lakeflow pipelines and jobs for materialization and for online publish. The offline store is Delta tables. The online store is Lakebase Postgres, or DynamoDB.
7. **Model Serving.** A control plane API (`/api/2.0/serving-endpoints`), an environment builder (container image or express deployment), serverless replicas with a request queue, a router with traffic split, and an optional route-optimized data plane. It needs the registry, Unity Catalog, secrets and the online store.
8. **Foundation Model APIs.** LLM capacity that Databricks operates behind the same endpoint API: shared pay-per-token pools and dedicated provisioned throughput.
9. **Unity Gateway.** A proxy in front of model services, provider connections and MCP servers. State: service configuration in Unity Catalog, rate-limit counters, budget estimates. Output: `system.ai_gateway.usage` and inference tables.
10. **AI Search.** An endpoint owns indexes. A sync pipeline reads the Delta change data feed, calls an embedding endpoint and writes the index.
11. **Agent stack.** Agent code and the `DurableAgentServer` library run on Databricks Apps. The Runtime Store, the memory stores and the session stores are in Lakebase. Tools come through MCP services. Traces go to MLflow.
12. **AI Runtime.** A scheduler for serverless GPU nodes. Inputs: a code snapshot, an environment (managed, or a Docker image in the Databricks artifact registry) and a command. Outputs: an MLflow run, logs and system metrics.
13. **AutoML.** A driver library on a classic cluster, or a serverless service for forecasts. Outputs: an MLflow experiment and generated notebooks.
14. **AI Functions.** SQL functions in the query engine. Each one calls a model endpoint for the rows.
15. **Data quality monitoring.** Serverless jobs. Outputs: metric tables, a dashboard and a system table.

External systems that the area needs: cloud object storage, Unity Catalog, Lakeflow Jobs, Lakeflow pipelines, a SQL warehouse, Lakebase Postgres, Zerobus Ingest, Databricks Apps, serverless compute, OAuth identity, third-party LLM providers.

## 3. Capability inventory

Conventions:

- Source paths with no prefix are relative to `https://docs.databricks.com/aws/en/`. Add `.md` to get markdown.
- `mlflow:` is `github.com/mlflow/mlflow`, directory `mlflow/protos/`, branch `master`.
- `sdk:` is `github.com/databricks/databricks-sdk-py`, directory `databricks/sdk/service/`, tag v0.170.0.
- Status "GA" means that the page has no preview label. Databricks puts a label on each preview feature. I did not find a separate GA statement for each row.

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
|---|---|---|---|---|---|
| D4-01 | Experiments | The user groups runs, models and traces. A workspace experiment has a path. A notebook gets its own experiment. | Fields: `experiment_id`, `name`, `artifact_location`, `lifecycle_stage`, tags, timestamps. With no active experiment, `mlflow.start_run()` logs to the notebook experiment. | GA | mlflow/experiments; mlflow:service.proto |
| D4-02 | Runs with parameters, metrics and tags | The user records each execution of training code. | `Run = {info, data, inputs, outputs}`. A metric point has `key`, `value` (double), `timestamp`, `step`, and optional `dataset_name`, `dataset_digest`, `model_id`. Status: RUNNING, SCHEDULED, FINISHED, FAILED, KILLED. | GA | mlflow:service.proto; mlflow/runs |
| D4-03 | Batch log API | A client sends many metrics, parameters and tags in one request. | `logBatch` accepts 1000 metrics, 100 params and 100 tags, 1000 items in total, in a request of 1 MB. Workspace rate limit: 120 requests each second. | GA | mlflow:service.proto; resources/limits |
| D4-04 | Artifact storage | The user stores files (plots, model files, tables) with a run or a model. | Default: `dbfs:/databricks/mlflow-tracking/<experiment-id>`. Alternative: a Unity Catalog volume path. The client uploads directly to storage (`getCredentialsForWrite`, `createMultipartUpload`, `getPresignedUploadPartUrl`). Limit: 5 GB for each file. | GA | mlflow/experiments; mlflow:databricks_artifacts.proto |
| D4-05 | Logged Models (MLflow 3) | The user tracks a model as its own object across training runs and evaluation runs. Each checkpoint can be one model. | `log_model()` makes a `LoggedModel` with a `model_id`. Status: PENDING, then READY or UPLOAD_FAILED (`finalizeLoggedModel`). Metrics link to a model and a dataset. URI: `models:/<model_id>`. The files are in the model path, not the run path. An active run is not necessary. | GA | mlflow/logged-model; mlflow/mlflow-3-install; mlflow:service.proto |
| D4-06 | Dataset and model lineage of runs | The user records the dataset that a run used and the models that it read or wrote. | `logInputs` and `logOutputs` attach `Dataset {name, digest, source_type, source, schema, profile}` and model IDs. `search_runs` accepts `models.model_id = '<id>'`. | GA | mlflow:service.proto; mlflow/logged-model |
| D4-07 | Autologging | The user gets parameters, metrics, model files and signatures with no log code. | Databricks calls `mlflow.autolog()` when a Python notebook attaches to a cluster. Serverless compute needs an explicit call. Libraries: scikit-learn, Spark MLlib, TensorFlow, Keras, PyTorch Lightning, XGBoost, LightGBM, Gluon, Fast.ai, statsmodels, PaddlePaddle, OpenAI, LangChain. | GA | mlflow/databricks-autologging |
| D4-08 | System metrics of a run | The user sees GPU, CPU and memory use for a run. | AI Runtime captures the metrics for each managed run. The run page shows them on the "System metrics" tab. | GA on AI Runtime. Unknown on other compute | machine-learning/ai-runtime/monitor-deploy/tracking-observability |
| D4-09 | Run search, comparison, delete and restore | The user filters runs by metric, parameter or tag, compares runs in charts, and deletes or restores runs. | The filter is a SQL subset: AND of binary comparisons. Delete is soft (`lifecycle_stage`). `mlflow.delete_runs` deletes at most 10000 runs older than a timestamp. | GA | mlflow:service.proto; mlflow/runs |
| D4-10 | Experiment permissions | The owner gives read, edit or manage access to an experiment. | Levels: `CAN_READ`, `CAN_EDIT`, `CAN_MANAGE`. | GA | sdk:ml.py (`ExperimentPermissionLevel`) |
| D4-11 | MLflow system tables | An admin queries experiments, runs and metric history with SQL across workspaces. | `system.mlflow.experiments_latest`, `runs_latest`, `run_metrics_history`. Records arrive in about one hour. | Public Preview | admin/system-tables/mlflow |
| D4-12 | Remote tracking | The user logs from a laptop or from a different workspace. | `mlflow.set_tracking_uri("databricks://...")`. Authentication: a personal access token, or OAuth for a service principal. | GA | mlflow/tracking-server-configuration |
| D4-13 | MLflow Model format | The user packages a model with its dependencies so that other tools can load it. | A directory with an `MLmodel` file, flavor data, `conda.yaml` and `requirements.txt`. `pyfunc` wraps Python code (`load_context`, `predict`). A signature and an input example give the schema. | GA | mlflow/models; mlflow/log-model-dependencies; machine-learning/model-serving/deploy-custom-python-code |
| D4-14 | Registered models and versions in Unity Catalog | The user registers a model as `catalog.schema.model`. Each registration makes a new version. | RPCs include `CreateModelVersion`, `GenerateTemporaryModelVersionCredentials`, `FinalizeModelVersion`. A new version must have a signature. Limits: 10,000 versions for each model, 1,000 models for each schema. | GA | machine-learning/manage-model-lifecycle; mlflow:databricks_uc_registry_service.proto; resources/limits |
| D4-15 | Aliases, tags and descriptions | The user points a name such as `Champion` at a version and moves it later. The user labels models and versions. | An alias is a mutable reference. A workload loads `models:/<name>@<alias>`. Limit: 10 aliases for each model. Tags are Unity Catalog tags. | GA | machine-learning/manage-model-lifecycle; resources/limits |
| D4-16 | Model permissions | The owner controls who can load, add versions to and manage a model. | Privileges: `EXECUTE` (load), `CREATE MODEL` on the schema, `CREATE MODEL VERSION`, `APPLY TAG`, `MANAGE`, ownership. `USE CATALOG` and `USE SCHEMA` are also necessary. | GA | machine-learning/manage-model-lifecycle |
| D4-17 | Model lineage | The user sees the tables, feature tables and functions that made a model version. | `mlflow.log_input` stores the table reference with the run. Registration copies it to the version (`EmitModelVersionLineage`). | GA | machine-learning/manage-model-lifecycle; mlflow:databricks_uc_registry_service.proto |
| D4-18 | Copy and share model versions | The user promotes a version from a `staging` catalog to a `prod` catalog, or shares a model with a different region. | `copy_model_version` copies between registered models. All workspaces of one metastore see the model. OpenSharing covers other regions and accounts. | GA | machine-learning/manage-model-lifecycle |
| D4-19 | Deployment jobs with approval | The user attaches a job to a model. Each new version starts evaluation, approval and deployment tasks. | A Lakeflow Job with the parameters `model_name` and `model_version`. It runs with the credentials of the model owner. The approval task checks a Unity Catalog tag. The model page shows status and an activity log. | Public Preview (approval: experimental) | mlflow/deployment-job |
| D4-20 | Workspace Model Registry | Old workspaces use stages, transition requests, comments and webhooks. | One registry for each workspace with `transitionModelVersionStage` and webhooks. Unity Catalog models have no stages and no webhooks. | Legacy | machine-learning/manage-model-lifecycle/workspace-model-registry; mlflow/model-registry-webhooks |
| D4-21 | Trace and span data model | The user records each agent request as a tree of steps. | A trace is a tree of spans. A span has inputs, outputs, times, attributes, events and a type: `CHAT_MODEL`, `CHAIN`, `AGENT`, `TOOL`, `EMBEDDING`, `RETRIEVER`, `PARSER`, `RERANKER`, `MEMORY`, `UNKNOWN`. The tag `mlflow.trace.session` groups traces. `TraceInfoV3` holds `trace_id`, previews, state, metadata, tags and assessments. | GA | mlflow3/genai/concepts/core-concepts; mlflow3/genai/tracing/manual-tracing; mlflow:service.proto |
| D4-22 | Instrumentation | The user turns on traces for a library with one call, or wraps functions in spans. | `mlflow.<library>.autolog()` for more than 20 libraries. Python: `@mlflow.trace`, `mlflow.start_span()`. TypeScript: `mlflow.trace()`, `mlflow.withSpan()` in `mlflow-tracing`. Async functions and generators work. The SDK writes traces asynchronously. | GA | mlflow3/genai/tracing/automatic-tracing; mlflow3/genai/tracing/manual-tracing |
| D4-23 | Trace storage in an experiment | The default store with no setup. | The experiment store keeps at most 100,000 traces for each experiment. | GA | mlflow3/genai/tracing/trace-unity-catalog |
| D4-24 | Trace storage in Unity Catalog | The user binds an experiment to a schema and gets Delta tables with OpenTelemetry data. | Four tables with a prefix. MLflow writes through Zerobus Ingest. A SQL warehouse reads. Table grants (`MODIFY`, `SELECT`) control access. | GA (managed warehouse: Beta) | mlflow3/genai/tracing/trace-unity-catalog |
| D4-25 | OTLP ingest and export | The user sends spans from an OpenTelemetry client, or sends MLflow spans to a different collector. | Ingest: `/api/2.0/otel/v1/traces` with the header `X-Databricks-UC-Table-Name`. Export: `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT`. `gen_ai.operation.name` maps to a span type. | GA | mlflow3/genai/tracing/trace-unity-catalog; mlflow3/genai/tracing/otel-export |
| D4-26 | Trace search and analysis | The user finds traces by tag, state, time or span attribute in the UI, the SDK or SQL. | RPCs: `searchTracesV3`, a long-running search operation, `queryTraceMetrics`. Unity Catalog traces accept SQL. | GA | mlflow:service.proto; mlflow:databricks_tracing.proto |
| D4-27 | Trace enrichment and redaction | The user adds tags, user context and session context, and masks sensitive data. | Tags and metadata on the trace. Custom span processors filter or mask data before export. | GA | mlflow3/genai/tracing/enrich-traces; mlflow3/genai/tracing/govern-redact |
| D4-28 | Assessments and feedback | A scorer, an end user or an expert attaches a judgment or a correct answer to a trace. | `Assessment {assessment_name, trace_id, span_id, source {HUMAN, LLM_JUDGE, CODE}, feedback or expectation, rationale, metadata, overrides, valid}`. | GA | mlflow:assessments.proto; mlflow3/genai/concepts/core-concepts |
| D4-29 | Code-based scorers | The user writes a Python function that scores a trace. | A `@scorer` function gets fields of the trace and returns `Feedback`. The same scorer runs offline and in production. Wrappers exist for DeepEval, RAGAS, Phoenix, TruLens and Guardrails. | GA | mlflow3/genai/eval-monitor/concepts/scorers |
| D4-30 | Built-in LLM judges | The user scores common quality dimensions with no code. | `RelevanceToQuery`, `RetrievalRelevance`, `Safety`, `RetrievalGroundedness`, `Correctness`, `RetrievalSufficiency`, `Guidelines`, `ExpectationsGuidelines`, `ToolCallCorrectness`, `ToolCallEfficiency`. Databricks hosts the default judge model. `model="<provider>:/<model>"` changes it. | GA | mlflow3/genai/eval-monitor/concepts/judges |
| D4-31 | Multi-turn judges | The user scores a full conversation. | `ConversationCompleteness`, `UserFrustration`, `KnowledgeRetention`, `ConversationalGuidelines`, `ConversationalRoleAdherence`, `ConversationalSafety`, `ConversationalToolCallEfficiency`. The input is a session. | GA | mlflow3/genai/eval-monitor/concepts/judges |
| D4-32 | Custom judges and judge alignment | The user writes a judge prompt and then tunes it with human labels. | A custom judge returns a number, a category or a boolean. `align()` uses the MemAlign optimizer by default. The docs recommend 50 to 100 labeled traces. | GA | mlflow3/genai/eval-monitor/custom-judge; mlflow3/genai/eval-monitor/align-judges |
| D4-33 | Evaluation harness | The user runs an agent against a dataset and gets scores for each row. | `mlflow.genai.evaluate(data, scorers, predict_fn)`. It calls the agent, captures one trace for each row, runs the scorers in a thread pool and stores an evaluation run. A token-bucket limiter controls the call rate. | GA | mlflow3/genai/eval-monitor/concepts/eval-harness |
| D4-34 | Evaluation datasets | The user keeps test cases with inputs and expected results. | A dataset is a table in a Unity Catalog schema. Record fields: `inputs`, `expectations`, `source` (human, document or trace), `tags`, audit fields. RPCs: `createDataset`, `upsertDatasetRecords`. | GA | mlflow3/genai/eval-monitor/concepts/eval-datasets; mlflow:service.proto |
| D4-35 | Production monitoring | The user schedules scorers on live traces with a sample rate and a filter. | `scorer.register()`, then `.start(sampling_config)`. A serverless job runs serialized scorers and writes feedback to the traces. Limit: 20 scorers for each experiment. A backfill job scores old traces. | Beta | mlflow3/genai/eval-monitor/production-monitoring; mlflow3/genai/eval-monitor/backfill-scorers |
| D4-36 | Synthetic test data | The user makes test questions from documents, or simulates users in multi-turn conversations. | `generate_evals_df` in the `databricks-agents` package. Conversation simulation with test scenarios. | Simulation: experimental | agents/agent-evaluation/synthesize-evaluation-set; mlflow3/genai/eval-monitor/conversation-simulation |
| D4-37 | Prompt Registry | The user versions prompt templates and loads them by alias. | A prompt is a named entity in a Unity Catalog schema. Versions are immutable and numbered. Aliases are mutable. Templates use `{{variable}}`. Formats: text, or a list of chat messages. | Beta | mlflow3/genai/prompt-version-mgmt/prompt-registry; mlflow:unity_catalog_prompt_service.proto |
| D4-38 | Prompt optimization | The user improves a prompt automatically against a dataset and scorers. | `GepaPromptOptimizer` (the GEPA algorithm). The result is a new prompt version. MLflow has RPCs for optimization jobs. | Beta | mlflow3/genai/prompt-version-mgmt/prompt-registry/automatically-optimize-prompts |
| D4-39 | Review App, labeling sessions and schemas | Domain experts chat with an agent or label traces in a web UI. | A labeling session is a special MLflow run with traces, assigned users and labeling schemas. A schema has a name, a type, a title and an input spec. `sync()` upserts expectations into a dataset. | GA (review queues: Beta) | mlflow3/genai/human-feedback/concepts/labeling-sessions; mlflow3/genai/human-feedback/concepts/labeling-schemas |
| D4-40 | Feature tables | The user declares a table with a primary key as a feature table. | Each Unity Catalog Delta table with a `PRIMARY KEY` constraint on non-null columns is a feature table. The user owns the pipeline that writes it. `create_table`, `write_table`. A Features UI shows tables, tags and lineage. | GA | machine-learning/feature-store/uc/feature-tables-uc |
| D4-41 | Time series feature tables | The user adds a timestamp key to get point-in-time joins. | `PRIMARY KEY (id, ts TIMESERIES)`. One timestamp key of `TimestampType` or `DateType`. No partition columns. | GA | machine-learning/feature-store/time-series |
| D4-42 | Point-in-time join | The user builds a training set with no future data. | An AS OF join. For each label row, it takes the newest feature row with a timestamp that is not later than the label timestamp. No match gives null. `lookback_window` drops old values. | GA | machine-learning/feature-store/time-series |
| D4-43 | FeatureLookup and training sets | The user selects features, names the join keys and loads a joined DataFrame. | `FeatureLookup` fields: table, `feature_names`, `lookup_key`, `timestamp_lookup_key`, `rename_outputs`, `default_values`, `lookback_window`. `create_training_set(df, feature_lookups, label, exclude_columns)` returns a `TrainingSet`. `load_df()` gives the data. Limit: 50 tables for each model. | GA | machine-learning/feature-store/train-models-with-feature-store; machine-learning/feature-store/concepts |
| D4-44 | Models packaged with feature metadata | The user logs a model that knows its features, then scores a table with only keys. | `fe.log_model()` stores the feature spec with the MLflow model and records lineage. `score_batch(df)` looks up the features. A value in the input overrides the lookup. | GA | machine-learning/feature-store/train-models-with-feature-store; machine-learning/feature-store/lineage |
| D4-45 | On-demand features | The user computes a feature from request-time inputs. | A Python UDF in Unity Catalog. `FeatureFunction` binds its inputs. The same function runs in training, in `score_batch` and in serving. Limit: 100 for each model. | GA | machine-learning/feature-store/on-demand-features |
| D4-46 | Feature Views (declarative features) | The user defines a feature as source, entity, time column, function and window. The platform computes it. | A `Feature` is a Unity Catalog object (`create_feature`, `register_feature`). The SDK computes point-in-time values for training directly from the source. It needs Databricks Runtime 17.0 ML or serverless compute. | GA (recommended for new work) | machine-learning/feature-store/feature-views; sdk:ml.py (`FeatureEngineeringAPI`) |
| D4-47 | Feature sources | The user reads from a table, a stream, a pipeline, the request or a different feature. | `DeltaTableSource` (with `filter_condition`, `transformation_sql`, `from_sql()`), `StreamSource` (Kafka), `SdpSource` (output table of a Lakeflow pipeline), `RequestSource`, `FeatureViewSource`. | GA | machine-learning/feature-store/feature-views-api-reference |
| D4-48 | Aggregation functions and time windows | The user declares aggregates on windows. | Functions: `Sum`, `Avg`, `Count`, `Min`, `Max`, `StddevPop`, `StddevSamp`, `VarPop`, `VarSamp`, `ApproxCountDistinct`, `ApproxPercentile`, `First`, `Last`, `FirstN`, `LastN`, `FirstDistinct`, `LastDistinct`. Also `ColumnSelection` and `CustomUDF`. Windows: rolling, tumbling, sliding, sawtooth, lifetime. | GA | machine-learning/feature-store/feature-views-api-reference |
| D4-49 | Materialization | The user tells the platform to compute and store features for reuse or for serving. | `materialize_features(features, offline_config, online_config, trigger)`. Databricks creates Lakeflow pipelines and jobs. Features with the same source and window share one table. Triggers: `CronSchedule`, `TableTrigger`, `StreamingMode`. Bundles and cost tags are in Private Preview. | GA | machine-learning/feature-store/materialized-features |
| D4-50 | Streaming features | The user gets features that update in less than one second. | `StreamSource`: p99 end-to-end latency of 200 ms, online store only, no backfill of history. `DeltaTableSource` with `StreamingMode` reads the change data feed in micro-batches. | GA | machine-learning/feature-store/feature-views; machine-learning/feature-store/streams |
| D4-51 | Backfill and purge | The user computes history again after a correction, or removes the values of an entity. | `backfill_features` starts an operation. `purge_feature_entities` removes values from the offline and online stores. | Backfill: GA. Purge: Beta | machine-learning/feature-store/backfill-features; machine-learning/feature-store/purge-feature-entities |
| D4-52 | Online Feature Store | The user creates a low-latency store for serving. | `create_online_store(name, capacity, read_replica_count)` makes a Lakebase Autoscaling project (Postgres). States: STARTING, AVAILABLE, UPDATING, FAILING_OVER, STOPPED, DELETING. | GA | machine-learning/feature-store/online-feature-store; sdk:ml.py (`OnlineStore`) |
| D4-53 | Publish a feature table | The user syncs an offline table to the online store. | `publish_table` with mode `TRIGGERED` (default, incremental), `CONTINUOUS` (streaming pipeline) or `SNAPSHOT` (full copy). It needs a primary key, non-null keys and the change data feed. | GA | machine-learning/feature-store/online-feature-store |
| D4-54 | Third-party online stores | The user publishes to a database outside Databricks. | With Unity Catalog: Amazon DynamoDB only. Aurora MySQL and RDS MySQL work only with the legacy workspace store. | GA (not recommended) | machine-learning/feature-store/third-party-online-stores |
| D4-55 | Automatic feature lookup in serving | The client sends only keys. The endpoint gets the features. | The endpoint reads the feature spec in the model, queries the online store and runs the on-demand UDFs. Types: integer, float, boolean, string, double, long, timestamp, date, short, array, map. | GA | machine-learning/feature-store/automatic-feature-lookup |
| D4-56 | Feature Serving endpoints | An application gets feature values through REST with no model. | A `FeatureSpec` (a Unity Catalog object) lists lookups and functions. A serving endpoint has the spec as its entity. Limit: 1000 features for each spec. | GA | machine-learning/feature-store/feature-function-serving |
| D4-57 | Workspace Feature Store | Old workspaces without Unity Catalog. | `FeatureStoreClient` with Hive metastore tables. | Deprecated | machine-learning/feature-store/workspace-feature-store |
| D4-58 | Custom model endpoints | The user deploys an MLflow model as a REST endpoint. | `POST /api/2.0/serving-endpoints` with `served_entities`. The service prepares an environment from the model dependencies, starts replicas and routes requests. A deployment takes about 10 minutes. | GA | machine-learning/model-serving/custom-models; machine-learning/model-serving/create-manage-serving-endpoints |
| D4-59 | Served entities and traffic split | The user serves many models or versions on one endpoint and sets a percentage for each. | `traffic_config.routes[{served_entity_name, traffic_percentage}]`. A request can also address one served entity directly. | GA | machine-learning/model-serving/serve-multiple-models-to-serving-endpoint; sdk:serving.py |
| D4-60 | Autoscaling and scale to zero | The user sets a concurrency range. | The scale unit is provisioned concurrency. Sizes: Small 0-4, Medium 8-16, Large 16-64, or `min_provisioned_concurrency` and `max_provisioned_concurrency`. Scale down occurs each five minutes. Scale to zero occurs after 30 minutes with no traffic. | GA | machine-learning/model-serving/custom-models |
| D4-61 | CPU and GPU workload types | The user selects the memory or the GPU of each replica. | `CPU` (4 GB), `CPU_MEDIUM` (8 GB), `CPU_LARGE` (16 GB), `GPU_SMALL` (1xT4), `GPU_MEDIUM` (1xA10G), `MULTIGPU_MEDIUM` (4xA10G), `GPU_MEDIUM_8` (8xA10G), `GPU_LARGE` (1xL40). The SDK enum also has `GPU_XLARGE` and `GPU_XLARGE_8`. | GA (`GPU_LARGE`: Beta) | machine-learning/model-serving/custom-models; sdk:serving.py |
| D4-62 | Zero-downtime configuration update | The user changes the model version or the size with no outage. | The old configuration serves until the new one is ready. Only one update runs at a time. A failed update keeps the old configuration. States: `NOT_UPDATING`, `IN_PROGRESS`, `UPDATE_FAILED`, `UPDATE_CANCELED`. | GA | machine-learning/model-serving/create-manage-serving-endpoints; sdk:serving.py |
| D4-63 | Environment build and express deployment | The user gets the model environment with no manual work. | The service installs the pip or conda dependencies of the model into a container image. Express deployment uses a prepared environment again for eligible models. | GA | machine-learning/model-serving/express-deployments |
| D4-64 | Route optimization | The user gets lower overhead and higher throughput. | A different URL and OAuth tokens. The user can set it only at creation. | GA | machine-learning/model-serving/route-optimization |
| D4-65 | Scoring request formats | A client sends rows or tensors. | JSON keys `dataframe_split`, `dataframe_records`, `instances`, `inputs`. Path: `/serving-endpoints/<name>/invocations`. | GA | machine-learning/model-serving/score-custom-model-endpoints |
| D4-66 | Environment variables, secrets, private libraries, validation | The user gives the model credentials and private code, and tests it before deployment. | Plain or secret-based environment variables (limit 50), an instance profile, wheels, `code_path`. `mlflow.models.predict(..., env_manager="virtualenv")` builds the dependencies in a clean environment. | GA | machine-learning/model-serving/store-env-variable-model-serving; machine-learning/model-serving/model-serving-pre-deployment-validation |
| D4-67 | Endpoint permissions and identity | The owner gives view, query or manage access. | Levels: `CAN_VIEW`, `CAN_QUERY`, `CAN_MANAGE`. The endpoint records its creator and uses that identity for Unity Catalog access. | GA | sdk:serving.py; machine-learning/model-serving/create-manage-serving-endpoints |
| D4-68 | Endpoint metrics, logs, events and telemetry | The user monitors latency, queue time, error rate, CPU, memory, GPU and concurrency. | UI metrics, build logs, server logs, an event log, an export API for Prometheus and Datadog. An OpenTelemetry collector in the endpoint pod can write logs, traces and metrics to Unity Catalog tables. | GA (telemetry tables: 9 regions) | machine-learning/model-serving/metrics-export-serving-endpoint; machine-learning/model-serving/custom-model-serving-uc-logs |
| D4-69 | Inference tables for custom models | The user logs each request and response to a Delta table. | Automatic capture to a new table. Rows arrive in about one hour. The table does not log a payload larger than 1 MB. | GA (configuration path named "legacy") | ai-gateway/inference-tables-serving-endpoints; machine-learning/model-serving/model-serving-limits |
| D4-70 | Triton backend | The user gets dynamic batches on GPU endpoints. | NVIDIA Triton Inference Server collects concurrent requests into batches before the model. | Beta | machine-learning/model-serving/serve-triton |
| D4-71 | Custom LLM serving | The user serves an open model with vLLM and gets an OpenAI-compatible API. | The user packages the server command and the environment (`env_pack`). The model must fit on one GPU of about 80 GB. | Public Preview | machine-learning/model-serving/serve-custom-llms |
| D4-72 | Foundation Model APIs: pay-per-token | The user calls hosted models with no endpoint setup. | Preconfigured endpoints (`databricks-*`) and services (`system.ai.*`). Limits: input tokens for each minute, output tokens for each minute, requests for each hour. `service_tier: "priority"` gives a request priority at a higher price. | GA | machine-learning/foundation-model-apis; machine-learning/foundation-model-apis/limits; machine-learning/foundation-model-apis/priority-mode |
| D4-73 | Provisioned throughput | The user buys dedicated capacity for a base model or a fine-tuned model. | Capacity in model units, or in tokens-per-second bands for old models. On-demand, or reserved for 1 or 3 months. The endpoint scales automatically in its range. | GA | machine-learning/foundation-model-apis/deploy-prov-throughput-foundation-model-apis; machine-learning/foundation-model-apis/model-units |
| D4-74 | Query APIs for LLMs | A client uses the OpenAI SDK or a provider-native format. | OpenAI-compatible chat, embeddings and Responses APIs. Anthropic Messages and Gemini native formats. Separate pages cover function calls, structured outputs, vision, reasoning and web search. | GA | machine-learning/model-serving/score-foundation-models; machine-learning/model-serving/provider-native-apis |
| D4-75 | External model endpoints | The user puts a serving endpoint in front of an external LLM provider. | A served entity with `external_model {provider, name, task, <provider>_config}`. Providers in the SDK: OpenAI, Anthropic, Amazon Bedrock, Google Vertex AI, Cohere, AI21 Labs, PaLM, Databricks Model Serving, custom. | Legacy | machine-learning/foundation-models/external-models; sdk:serving.py |
| D4-76 | Batch inference | The user scores a table with a model from SQL, a job or a pipeline. | `ai_query` and the task functions call endpoints with managed parallelism and retries. `score_batch` and `mlflow.pyfunc` cover classic models. Lakeflow pipelines and Structured Streaming give incremental runs. | Public Preview (AI Functions for batch) | machine-learning/model-inference; large-language-models/batch-inference-pipelines |
| D4-77 | Model services | The user calls a stable name. An admin changes the model behind it. | A Unity Catalog securable `catalog.schema.name`. It translates and routes requests to one or more destinations. Databricks provides services in `system.ai`. Privileges: `EXECUTE`, `CREATE SERVICE`, `READ METADATA`, `MANAGE`. | GA | unity-gateway/concepts; ai-gateway/model-services |
| D4-78 | Model provider services | An admin registers an external LLM provider with a central key. | A securable that holds the provider connection. A request header selects it. The gateway adds the credentials. | GA | unity-gateway/concepts; ai-gateway/model-provider-services |
| D4-79 | Traffic split and session affinity | The user divides traffic between at most 5 destinations. | A random selection by weight for each request. A session header pins a session to one destination, which keeps prefix caches. | GA | ai-gateway/configure-traffic-splitting |
| D4-80 | Fallbacks | The user lists backup destinations. | On a 429 or 5xx error, the gateway tries the fallbacks in the given sequence. It does not apply the traffic split again. | GA | ai-gateway/configure-traffic-splitting |
| D4-81 | Rate limits | An admin limits requests or tokens for each minute. | Levels: service, default for each user, custom for a user, a service principal or a group. Limit: 20 rate limits for each service. Too many requests get HTTP 429. | GA | ai-gateway/rate-limits |
| D4-82 | Budgets | An admin sets spend thresholds that send email or block usage. | Shared monthly thresholds, and daily or monthly thresholds for each user. Budgets are additive. Enforcement is approximate and near real time. | GA (external spend and webhooks: Beta) | ai-gateway/budgets |
| D4-83 | Service policies (guardrails) | An admin attaches checks to requests and responses. | Built-in: `system.ai.block_jailbreak`, `system.ai.block_hallucination`, `system.ai.detect_sensitive_data`. Custom: a SQL UDF that takes `(event VARIANT)`, or an LLM judge. External: a vendor API. | Beta | ai-gateway/moderate-tutorial; ai-gateway/govern-mcp-service |
| D4-84 | Usage tracking and gateway inference tables | An admin queries requests, tokens, latency and routes. The user logs payloads. | `system.ai_gateway.usage` (records in about one hour). An inference table that the gateway creates after the first request, with `request_id`, `invocation_id`, `request_tags`, `status_code`, `latency_ms`. | GA | ai-gateway/usage-tracking; ai-gateway/inference-tables |
| D4-85 | MCP services | An admin registers MCP servers, selects the tools and sets limits and policies. | A securable. `EXECUTE` permits calls. Tools that are not selected do not appear in `tools/list`. Policies run `ON CALL` and `ON RESULT`. Rate limits use requests for each minute. | GA (policies: Beta) | ai-gateway/govern-mcp-service |
| D4-86 | Governance of coding agents | An admin sends Claude Code, Codex, Cursor, Copilot and others through the gateway. | Client configuration, the `ug` CLI, budgets and usage tables. I did not read these pages in detail. | GA | ai-gateway/coding-agent-quickstart |
| D4-87 | AI Gateway on serving endpoints | The older configuration for each endpoint. | `put_ai_gateway` with rate limits (key ENDPOINT, USER, USER_GROUP, SERVICE_PRINCIPAL; period MINUTE), guardrails (safety with Llama Guard; PII with Presidio and BLOCK, MASK or NONE; keywords; topics), fallbacks, usage tracking, inference tables. | Legacy | ai-gateway/overview-serving-endpoints; sdk:serving.py |
| D4-88 | Search endpoints | The user creates the compute that serves indexes. | Types: `STANDARD` (about 320 million vectors at dimension 768) and `STORAGE_OPTIMIZED` (more than one billion vectors, about 250 ms more latency, faster index builds). Limit: 50 indexes for each endpoint. | GA | ai-search/ai-search; sdk:vectorsearch.py; resources/limits |
| D4-89 | Delta Sync index | The user makes an index that follows a source table. | A pipeline reads the change data feed of the table. Modes: `TRIGGERED` and `CONTINUOUS`. A standard endpoint updates incrementally. A storage-optimized endpoint builds part of the index again at each sync and supports only `TRIGGERED`. | GA | ai-search/create-ai-search |
| D4-90 | Embedding options | The user gives a text column, or a column of vectors. | Managed: the index calls an embedding model endpoint at sync time and at query time. A second endpoint can serve the queries. An optional writeback table keeps the vectors. Self-managed: an `array<float>` column, maximum dimension 4096. | GA | ai-search/ai-search; ai-search/create-ai-search; resources/limits |
| D4-91 | Direct Vector Access index | The user writes and deletes vectors through the API. | `upsert_data_vector_index`, `delete_data_vector_index`. Standard endpoints only. Request limit: 10 MB. | GA | ai-search/create-ai-search; sdk:vectorsearch.py |
| D4-92 | ANN, hybrid and full-text queries | The user searches by vector, by text, or by the two together. | HNSW with L2 distance. Keyword scores use Okapi BM25. Hybrid search merges the two result lists with Reciprocal Rank Fusion (`rrf_param` = 60). `query_type="FULL_TEXT"` gives keyword search only. | GA (full-text: Beta) | ai-search/ai-search; ai-search/query-ai-search |
| D4-93 | Filters | The user restricts results by metadata columns. | Standard endpoint: a dictionary with the operator in the key (`NOT`, `<`, `<=`, `>`, `>=`, `OR`, `LIKE` on tokens). Storage-optimized endpoint: a SQL-like filter string. | GA | ai-search/filtering-guide; ai-search/query-ai-search |
| D4-94 | Reranker | The user improves the sequence of the results. | A query option `reranker {model, parameters {columns_to_rerank}}`. A page gives a procedure to fine-tune a reranker. | GA | sdk:vectorsearch.py (`RerankerConfig`); ai-search/reranker-finetuning |
| D4-95 | High QPS | The user provisions capacity for a target throughput. | `target_qps` on a standard endpoint. The scale is best effort. The user pays for the capacity with or without traffic. | GA | ai-search/create-ai-search; ai-search/high-qps |
| D4-96 | SQL and MCP access to an index | The user queries an index from SQL, or gives it to an agent as a tool. | The `vector_search()` SQL function. The MCP URL `/api/2.0/mcp/ai-search/{catalog}/{schema}/{index_name}`. | SQL: GA. MCP: Public Preview | sql/language-manual/functions/vector_search; agents/mcp-tools/ai-search |
| D4-97 | Agent Bricks CLI | The developer makes, runs and deploys an agent project from a terminal. | `agentbricks init`, `agentbricks dev`, `agentbricks deploy`. The file `agent.toml` declares tools, memory, sessions and tracing. Templates: LangGraph and OpenAI Agents SDK. | Beta | agents/custom-agents/agent-bricks-cli |
| D4-98 | Durable agent server (AgentKit) | The agent runs behind one HTTP API with synchronous, streaming and background modes. A run survives a restart. | `DurableAgentServer` is a FastAPI application. `POST /api/invocations`. It stores the request, status, heartbeats, events and result of each invocation in a Runtime Store. A stopped heartbeat starts a new attempt through the `@app.recover` handler. | No label on the page. The CLI is Beta | agents/deploy/agent-server |
| D4-99 | Agent Runtime | The developer gets a hosted endpoint with an identity. | The agent server runs as a Databricks App with the name `agent-bricks-<name>` and a service principal. `--instances` adds instances. The header `X-Routing-Key` keeps a session on one instance. | No label on the page. The CLI is Beta | agents/deploy/agent-runtime |
| D4-100 | Agent memory and sessions | The agent keeps facts between conversations and keeps the conversation history. | Memory store: entries with `content`, `description`, `path` and an actor, with natural-language search. Session store: sequenced session items with append, pop and fork. The two stores are in Lakebase. | Beta | agents/agent-memory/managed-memory; agents/agent-memory/managed-sessions; sdk:agentkit.py |
| D4-101 | Sandbox | The agent runs the code that it writes. | An isolated environment with a home directory that persists. It is a tool in `agent.toml` and the MCP service `system.ai.sandbox`. | Beta | agents/deploy; agents/custom-agents/code-interpreter-tools |
| D4-102 | MCP servers from Databricks | The agent uses hosted tools with no server to operate. | `system.ai.genie_one_mcp`, `dbsql`, `web_search`, `sandbox`. External services with OAuth for each user: `slack`, `github`, `atlassian`, `asana`, `google_drive`, `google_calendar`, `gmail`, `microsoft_365`. | Genie One: GA. `dbsql`, `sandbox`, `web_search`: Beta | agents/mcp-tools/built-in-mcp-services |
| D4-103 | MCP for functions, indexes and Genie Agents | The agent calls a Unity Catalog function, an AI Search index or a Genie Agent as a tool. | `/api/2.0/mcp/functions/{catalog}/{schema}/{function_name}`, `/api/2.0/mcp/ai-search/...`, `/api/2.0/mcp/genie/{genie_space_id}`. | Public Preview | agents/mcp-tools/uc-functions; agents/mcp-tools/genie-agent |
| D4-104 | External and custom MCP servers | The user registers a third-party server, or operates a server of their own. | External: registration in the Unity Gateway UI with a Unity Catalog connection. Custom: an MCP server on Databricks Apps from a template. | GA | agents/mcp-tools; agents/mcp-tools/custom-mcp |
| D4-105 | Skills in Unity Catalog | The user publishes `SKILL.md` instruction files for agents. | A skill is a securable. An agent downloads it or loads it through MCP. | Beta | agents/uc-skills |
| D4-106 | Document agents | The user parses, extracts and classifies documents in a UI, in SQL or through an API. | Information Extraction, Classification and Document Parsing. They use `ai_extract`, `ai_classify` and `ai_parse_document`. | GA (asynchronous API: Beta) | agents/agent-bricks/intelligent-document-processing |
| D4-107 | Legacy agent products | Current users keep them. New users do not start with them. | Knowledge Assistant (chatbot on documents), Supervisor Agent (coordination of many agents), Custom LLM, Supervisor API, agents as MLflow models on Model Serving, AI Playground. The SDK still has their APIs. | Legacy or deprecated | agents/legacy; sdk:knowledgeassistants.py; sdk:supervisoragents.py |
| D4-108 | Omnigent | The user operates coding agents with one harness. | A meta-harness for Claude Code, Codex and others, with a web UI, sessions, policies and tools. | Beta | omnigent |
| D4-109 | Databricks Runtime ML | The user gets a cluster image with ML libraries. | A runtime with tested versions of the popular ML and deep learning libraries, for CPU and GPU clusters. | GA | machine-learning/databricks-runtime-ml |
| D4-110 | AutoML classification and regression | The user gives a table and a target column. AutoML trains models and ranks them. | It prepares data, splits it 60/20/20, and runs trials of decision trees, random forests, logistic or linear regression, XGBoost and LightGBM. It logs MLflow runs and makes one notebook for each trial. | GA. Not built in from Databricks Runtime 18.0 ML | machine-learning/automl; machine-learning/automl/classification-data-prep |
| D4-111 | AutoML forecasts | The user forecasts a time series. | Prophet and Auto-ARIMA on classic compute. The serverless version adds DeepAR. | Classic: GA. Serverless: Public Preview | machine-learning/automl; machine-learning/train-model/serverless-forecasting |
| D4-112 | Distributed training on Spark clusters | The user trains on many nodes. | `TorchDistributor`, the DeepSpeed distributor, Spark ML, `xgboost.spark` (Public Preview), Ray on Spark. | GA | machine-learning/train-model/distributed-training; machine-learning/ray |
| D4-113 | AI Runtime (serverless GPU) | The user runs training on managed GPUs from a notebook, a job or a CLI. | Nodes: 1xA10, 1xH100, 8xH100, 8xB300. `databricks air run` sends a YAML workload: compute, environment, command, code source, secrets, `max_retries` (default 3), `timeout_minutes`. `num_accelerators` sets the number of nodes. | GA (8xB300 and custom Docker images: Public Preview) | machine-learning/ai-runtime/overview; machine-learning/ai-runtime/connecting/cli/yaml-config |
| D4-114 | Multi-GPU training in notebooks | The user puts a decorator on a function to run it on all GPUs of the node. | `@distributed` supports PyTorch DDP, FSDP and DeepSpeed. Each call makes an MLflow run. | Beta | machine-learning/ai-runtime/connecting/distributed-training |
| D4-115 | GPU data loaders and checkpoints | The user streams files from volumes and saves checkpoints. | `UCVolumeDataset` copies each file to a local cache. `DataLoader` is a subclass of the PyTorch loader. `UCVolumeWriter` and `UCVolumeReader` are for checkpoints. `UCDataset` streams tables (Beta). | GA | machine-learning/ai-runtime/guides/performance-and-resiliency |
| D4-116 | Hyperparameter tuning | The user searches hyperparameters in parallel. | Optuna with `MlflowStorage` (the tracking server is the Optuna store) and `MlflowSparkStudy` (parallel studies on PySpark executors). Ray Tune. Spark MLlib `CrossValidator` logs to MLflow automatically. Hyperopt is not in the runtime after 16.4 LTS ML. | GA | machine-learning/automl-hyperparam-tuning |
| D4-117 | Foundation Model Fine-tuning | A managed API and UI to fine-tune LLMs. | Not available. The `databricks_genai` package and the UI are gone. The docs now show LLM fine-tuning with user code on AI Runtime (D4-113). | EoL | large-language-models/foundation-model-training |
| D4-118 | `ai_query` | The user calls a model endpoint for each row in SQL or Python. | Arguments: endpoint, request, `returnType`, `failOnError`, `modelParameters`, `responseFormat`, `files`. The engine controls parallel calls and retries. Not available on Classic SQL warehouses. | GA | large-language-models/ai-query; sql/language-manual/functions/ai_query |
| D4-119 | Task functions for text | The user translates, summarizes, classifies and extracts in SQL. | `ai_analyze_sentiment`, `ai_classify`, `ai_extract`, `ai_fix_grammar`, `ai_gen`, `ai_mask`, `ai_similarity`, `ai_summarize`, `ai_translate`, `ai_decide` (Beta). | GA | large-language-models/ai-functions |
| D4-120 | Document and audio functions | The user parses documents, prepares search chunks and transcribes audio. | `ai_parse_document` reads PDF, JPG, PNG, DOC/DOCX and PPT/PPTX and returns a `VARIANT`. Limits: 500 pages, 100 MB. Beta functions: `ai_prep_search`, `ai_search`, `ai_enrich`, `ai_transcribe`. | GA and Beta | sql/language-manual/functions/ai_parse_document; large-language-models/ai-functions |
| D4-121 | Prediction functions | The user forecasts or predicts from SQL. | `ai_forecast` (a table-valued function). Beta functions: `ai_predict_class`, `ai_predict_value`, `ai_detect_anomalies`, `ai_top_drivers`. | GA and Beta | large-language-models/ai-functions |
| D4-122 | Asynchronous API and job task for AI Functions | An application sends a batch of files. A job processes new files on a schedule. | The input and the output are files in a volume. The job task processes only inputs that are new or changed. | Beta | large-language-models/ai-functions; sdk:aifunctions.py |
| D4-123 | `FILE` type and file UDFs | The user stores governed file references in a table column and reads the files in UDFs. | A `FILE` value has `uri`, `size`, `content_type` and `checksum`. `FILE MANAGED` connects the file lifetime to the rows. `as_local_file()` and `open()` read the content. | Beta | unstructured/file; unstructured/file-udfs |
| D4-124 | Data profiling with drift metrics | The user tracks statistics, drift and model quality of a table or an inference log. | Profile types: time series, inference, snapshot. A serverless job writes `<table>_profile_metrics` and `<table>_drift_metrics` and makes a dashboard. Drift: chi-squared test, KS test, total variation, L-infinity, Jensen-Shannon, Wasserstein, population stability index. | GA | data-governance/unity-catalog/data-quality-monitoring/data-profiling; .../data-profiling/monitor-output |
| D4-125 | Anomaly detection for tables | The user turns on freshness and completeness checks for a schema. | A background job makes a model of commit times and row counts for each table. Results go to `system.data_quality_monitoring.table_results`. | GA (percent null: Beta) | data-governance/unity-catalog/data-quality-monitoring/anomaly-detection |
| D4-126 | MLOps Stacks and CI/CD guidance | The team starts a project with pipelines, tests and CI workflows. | `databricks bundle init mlops-stacks` makes a bundle with ML code, resource definitions and GitHub Actions or Azure DevOps workflows. The docs recommend the promotion of code, not models. | GA | machine-learning/mlops/mlops-stacks; machine-learning/mlops/mlops-workflow |

## 4. User-facing surface

### REST paths that the docs show

- MLflow tracking (names from the limits page): `/mlflow/experiments/{create, delete, restore, update, get, get-by-name, list, search, set-experiment-tag}`.
- `/mlflow/runs/{create, update, delete, restore, get, search, log-metric, log-param, log-batch, log-inputs, set-tag, delete-tag}`, `/mlflow/metrics/get-history`, `/mlflow/artifacts/list`.
- `/mlflow/logged-models`, `/mlflow/logged-models/{model_id}`, `.../tags`, `.../params`, `/mlflow/logged-models/search`, `.../artifacts/directories`.
- Workspace registry (legacy): `/mlflow/registered-models/*`, `/mlflow/model-versions/*`, `/mlflow/model-versions/transition-stage`, `/mlflow/model-versions/transition-requests/*`, `/mlflow/webhooks/*`.
- Model grants: `PATCH /api/2.1/unity-catalog/permissions/function/{full_name}`.
- Serving control: `POST /api/2.0/serving-endpoints`, `PUT /api/2.0/serving-endpoints/{name}/config`, `POST /api/2.0/serving-endpoints/pt`.
- Serving query: `POST /serving-endpoints/<name>/invocations`, `/serving-endpoints/responses`.
- Gateway query: `/ai-gateway/mlflow/v1/chat/completions`, `/ai-gateway/mlflow/v1/embeddings`, `/ai-gateway/mlflow/v1/responses`, `/ai-gateway/openai/v1/chat/completions`.
- Gateway control: `/api/2.1/unity-catalog/model-provider-services/<name>`.
- Trace ingest: `/api/2.0/otel/v1/traces`.
- AI Search: `/api/2.0/vector-search/endpoints`, `/api/2.0/vector-search/indexes`.
- MCP: `/api/2.0/mcp/sql`, `/api/2.0/mcp/functions/{catalog}/{schema}/{function_name}`, `/api/2.0/mcp/ai-search/{catalog}/{schema}/{index_name}`, `/api/2.0/mcp/genie/{genie_space_id}`.
- Agent invocation (on the app URL): `POST /api/invocations`, `GET /api/invocations/<id>`, `GET /api/invocations/<id>/events?after=<event-id>`.
- Token exchange: `/oidc/v1/token`.

### RPC groups in open-source MLflow (`mlflow/protos`)

- `service.proto` (148 RPCs): experiments, runs, metrics, tags, `logBatch`, `logInputs`, `logOutputs`, artifacts and presigned URLs, traces (V2 and V3), logged models, assessments, issues, label schemas, datasets and dataset records, scorers, gateway secrets, gateway endpoints, gateway model definitions, endpoint bindings, budget policies, guardrails, prompt optimization jobs, review queues, workspaces.
- `model_registry.proto` (21): registered models, versions, stages, tags, aliases.
- `databricks_uc_registry_service.proto` (22): the same set without stages, plus temporary credentials, finalize and lineage.
- `unity_catalog_prompt_service.proto` (20): prompts, prompt versions, aliases, tags, links to models, traces and runs.
- `databricks_tracing.proto` (20): trace info, search, Unity Catalog trace locations, assessments, links between traces and runs.
- `mlflow_artifacts.proto` (8) and `databricks_artifacts.proto` (9): upload, download, multipart upload, credentials.
- `webhooks.proto` (6): create, list, get, update, delete, test.

### SDK classes (databricks-sdk-py v0.170.0) and their operations

- `ExperimentsAPI`: experiments, runs, `log_batch`, `log_inputs`, `log_outputs`, logged models, issues, `search_runs`, `delete_runs`, `restore_runs`, permissions.
- `ModelRegistryAPI` (workspace registry): models, versions, stages, transition requests, comments, webhooks, permissions.
- `FeatureEngineeringAPI`: features, feature specs, materialized features, materialization sets, streams, Kafka configurations, `backfill_features`, `purge_feature_entities`, operations.
- `FeatureStoreAPI`: `create_online_store`, `update_online_store`, `delete_online_store`, `list_online_stores`, `publish_table`, `delete_online_table`.
- `MaterializedFeaturesAPI`: feature tags, `get_feature_lineage`.
- `ForecastingAPI`: `create_experiment`, `get_experiment`.
- `ServingEndpointsAPI`: `create`, `update_config`, `delete`, `get`, `list`, `query`, `put_ai_gateway`, `put` (rate limits, deprecated), `patch` (tags), `build_logs`, `logs`, `export_metrics`, `get_open_api`, `http_request`, `patch_telemetry_config`, `update_notifications`, provisioned throughput create and update, permissions.
- `VectorSearchEndpointsAPI`: create, get, list, delete, `patch_endpoint`, `start_endpoint`, `stop_endpoint`, budget policy, tags, metrics, permissions.
- `VectorSearchIndexesAPI`: `create_index`, `get_index`, `list_indexes`, `delete_index`, `sync_index`, `query_index`, `query_next_page`, `scan_index`, `upsert_data_vector_index`, `delete_data_vector_index`.
- `AgentKitAPI`: memory stores, memories (`search_memories`, `extract_memories`), session stores, sessions (`append_session_items`, `pop_session_item`, `fork_session`), store permissions.
- `AiFunctionsAPI`: `ai_classify`, `ai_decide`, `ai_extract`, `ai_parse_document`, batch create, get, list, cancel.
- `DataQualityAPI`: monitors and refreshes.
- `KnowledgeAssistantsAPI`, `SupervisorAgentsAPI`, `AgentBricksAPI` (custom LLM): legacy products.

### Python entry points

- Tracking: `mlflow.set_tracking_uri`, `set_experiment`, `start_run`, `log_param`, `log_metric`, `log_input`, `autolog`, `<flavor>.log_model`, `search_runs`, `search_logged_models`, `get_logged_model`, `delete_runs`.
- Registry: `mlflow.register_model`, `MlflowClient.copy_model_version`, `create_registered_model(name, deployment_job_id=...)`, `update_registered_model`, `delete_model_version`, `delete_registered_model`.
- GenAI: `@mlflow.trace`, `mlflow.start_span`, `mlflow.search_traces`, `mlflow.genai.evaluate`, `mlflow.genai.scorers.*`, `@scorer`, `Scorer.register`, `.start`, `.update`, `.stop`, `ScorerSamplingConfig`, `mlflow.genai.datasets.create_dataset`, `mlflow.genai.register_prompt`, `load_prompt`, `set_prompt_alias`, `mlflow.genai.label_schemas.create_label_schema`, `LabelingSession.sync`.
- Feature Store (`databricks-feature-engineering`): `FeatureEngineeringClient.create_table`, `write_table`, `create_training_set`, `log_model`, `score_batch`, `publish_table`, `create_online_store`, `update_online_store`, `create_feature_spec`, `create_feature`, `register_feature`, `get_feature`, `delete_feature`, `materialize_features`, `list_materialized_features`, `delete_materialized_feature`, `compute_features`, `refresh_sdp_source`.
- AI Search: `databricks-ai-search` (`AISearchClient`).
- AI Runtime: `databricks-sdk-air` (`@distributed`, `databricks.air.data.*`).
- Agents: `databricks_agentkit` (`DurableAgentServer`, `InvocationContext`, `AgentKitClient`, `configure_tracing`).
- AutoML: `databricks.automl` (classify, regress, forecast).

### CLI commands

- `databricks air run` and the other `databricks air` commands (GPU workloads).
- `agentbricks login`, `logout`, `init`, `doctor`, `dev`, `memory`, `sessions`, `tools`, `mcp`, `tracing`, `deploy`, `deployments` (`list`, `get`, `wait`, `logs`, `start`, `stop`, `delete`), `endpoint`, `experimental`.
- `ug usage` (budget status for a developer).
- `databricks bundle init mlops-stacks`.
- `databricks account budgets create`.
- `databricks vector-search-endpoints`, `databricks vector-search-indexes`.
- `databricks data-quality` (current), `databricks quality-monitors` (deprecated).

### SQL

- `CREATE TABLE ... CONSTRAINT ... PRIMARY KEY (id, ts TIMESERIES)`, `ALTER TABLE ... ADD CONSTRAINT`.
- `GRANT CREATE MODEL ON SCHEMA`, `GRANT ... ON FUNCTION` (models).
- `ai_query`, the `ai_*` task functions, `vector_search()`.
- `CREATE FUNCTION` for Python UDFs (on-demand features) and for policy functions.

### UI pages

- Experiments: runs table, charts, Models tab, Traces, Datasets, labeling sessions, prompts.
- Run page: parameters, metrics, Artifacts, System metrics.
- Catalog Explorer model page: versions, aliases, deployment job status, activity log, Lineage tab, Traces panel.
- Serving: endpoint list, endpoint page with Events, Logs, Metrics and configuration.
- Features: feature tables, Feature Views, online stores.
- Unity Gateway (some pages name the sidebar entry "AI Gateway"): Models, MCPs, Policies, rate limits, budgets, usage dashboard.
- AI Search: endpoints and indexes. Review App. Agent Bricks UI for document agents. Governance Hub (Cost, AI and Data pages).

## 5. Semantics that a re-implementation must get right

Each rule has a quote from the source. Proto quotes are comments in `mlflow/protos/service.proto`.

### 5.1 Tracking

1. **Batch size.** "A single request can contain up to 1000 metrics, and up to 1000 metrics, params, and tags in total." The same comment gives 100 params and 100 tags. "A single JSON-serialized API request may be up to 1 MB in size".
2. **Key and value sizes.** `LogParam`: "Name of the param. Maximum size is 255 bytes." and "String value of the param being logged. Maximum size is 6000 bytes." Tags: "All storage backends are guaranteed to support tag values up to 20000 bytes in size." The batch comment gives a different number: "Param and tag values can be up to 250 characters in length". The proto does not agree with itself.
3. **Run search grammar.** "The syntax is a subset of SQL that supports ANDing together binary operations between a param, metric, or tag and a constant." "Supported operators are `=`, `!=`, `>`, `>=`, `<`, and `<=`." Names with special characters use double quotes: `metrics."model class"`.
4. **Search page size.** "Maximum number of runs desired. If unspecified, defaults to 1000. All servers are guaranteed to support a `max_results` threshold of at least 50,000".
5. **Metric filter value.** "By default, metric values are filtered based on the last logged value. Using `MIN` or `MAX` lets you search for runs based on the minimum or maximum metric values" (mlflow/runs).
6. **Duplicate metric points are kept.** The history table has a `record_id`: "A unique identifier of the metric to distinguish between identical values". The summary keeps latest, minimum and maximum. "If any NaN value was recorded for a metric, the value will be NaN" (admin/system-tables/mlflow).
7. **Soft delete.** Runs and experiments have a `lifecycle_stage`. Views are `ACTIVE_ONLY`, `DELETED_ONLY`, `ALL`. `mlflow.delete_runs`: "The maximum allowed value for max_runs is 10000."
8. **Default experiment.** "If no active experiment is set, runs are logged to the notebook experiment." "When you delete a notebook experiment, the notebook is also deleted."
9. **Artifact visibility.** "When you store an artifact in a location other than MLflow-managed DBFS (default) or Unity Catalog volumes, the artifact does not appear in the MLflow UI. Models stored in locations other than these cannot be registered in Model Registry." "The upload and download file size limits are both 5GB."
10. **Model identity in MLflow 3.** The URI "is of the format `models:/<model_id>` (rather than `runs:/<run_id>/<artifact_path>` as in MLflow 2.x)". "MLflow no longer requires a run to be active when logging a model". "In MLflow 3, model artifacts are now stored in a different location, under the model's artifact path".
11. **Model status.** `LOGGED_MODEL_PENDING`, then `LOGGED_MODEL_READY` or `LOGGED_MODEL_UPLOAD_FAILED`. The client calls `finalizeLoggedModel` after the upload.
12. **Autologging scope.** "Databricks Autologging is not applied to runs created using the MLflow fluent API with `mlflow.start_run()`." "Autologging is not automatically enabled on serverless compute."

### 5.2 Model registry

1. **Signature.** "New ML model versions in UC must have a model signature." With a signature, "model inputs are checked at inference and an error is reported if the inputs do not match the signature."
2. **Securable type.** "In Unity Catalog, registered models are a subtype of the `FUNCTION` securable object."
3. **Privileges.** New model: "`CREATE MODEL` and `USE SCHEMA` privileges on the enclosing schema, and `USE CATALOG`". New version: "you must be the owner of the registered model, or have the `CREATE MODEL VERSION` privilege on it". Load: "`EXECUTE` privilege on the registered model". Set an alias: "Owner of the registered model".
4. **Aliases.** "Model aliases allow you to assign a mutable, named reference to a particular version of a registered model." A batch job that loads `models:/prod.ml_team.iris_model@Champion` "automatically picks it up on its next execution".
5. **No stages.** "Stages are not supported for models in Unity Catalog." "The model version's enclosing catalog, schema, and registered model reflect its environment (`prod`) ... but not its deployment status."
6. **Search limits.** "The `order_by` parameter is not supported". "Tag-based filters ... are not supported". "Operators other than exact equality (for example, `LIKE`, `ILIKE`, `!=`) are not supported".
7. **Delete.** "You cannot undo this action. When you delete a model, all model artifacts stored by Unity Catalog and all the metadata associated with the registered model are deleted."
8. **Version create protocol (inferred from RPC names).** `CreateModelVersion`, then an upload with `GenerateTemporaryModelVersionCredentials`, then `FinalizeModelVersion`.
9. **Deployment job contract.** "A deployment job must have two job parameters: `model_name` and `model_version`." "The deployment job will auto-trigger using the model owner's credentials. This means that giving a user `CREATE MODEL VERSION` permission ... allows the user to execute arbitrary code".
10. **Approval rule.** "Approval tasks are identified by job task names that start with "approval" (case-insensitive), and will pass when the Unity Catalog tag is set to `Approved`". "The first run of the deployment job will **always** fail on an approval task". Approve "automatically repairs the job run and adds a Unity Catalog tag".

### 5.3 Traces, evaluation and prompts

1. **Trace shape.** "Internally, a trace is a tree of **spans**. ... The root span represents the full agent request". A third-party OTLP trace shows in an experiment "as long as they have a root span".
2. **Storage choice is permanent.** "An experiment can only be bound to a Unity Catalog trace location at experiment creation time." "Once you bind an experiment to a UC trace location, you cannot reassign the experiment to a different UC trace location."
3. **Grants.** "`ALL_PRIVILEGES` is not sufficient for Unity Catalog trace tables. Grant `MODIFY` and `SELECT` explicitly." All users with table access see all traces in the tables, for all experiments.
4. **No delete API on table storage.** "Deleting individual traces is not supported for traces stored in Unity Catalog."
5. **Write path.** "Traces are written asynchronously to minimize performance impact." The docs give about 1 ms for a 10 KB trace, 50 to 100 ms for 1 MB, and more than 150 ms for 10 MB.
6. **Assessment fields.** `source_type` is `HUMAN`, `LLM_JUDGE` or `CODE`. An assessment has `overrides` (the ID of a replaced assessment) and `valid` (assessments.proto).
7. **Scorer contract.** "receive a trace → extract relevant fields → evaluate → return `Feedback`."
8. **Evaluation modes.** Direct: "Runs your app on test inputs, capturing traces", then "Applies scorers", then "Stores results as traces with scorer feedback in the active MLflow experiment." Answer sheet: the user gives outputs or traces, and `evaluate()` "constructs traces from the inputs and outputs".
9. **Evaluation rate control.** `MLFLOW_GENAI_EVAL_PREDICT_RATE_LIMIT` is `auto` by default: "an adaptive rate starting at 10 calls per second". `MLFLOW_GENAI_EVAL_MAX_RETRIES` is 3 for 429 errors.
10. **Dataset record.** `inputs` is required. `expectations` is optional. Reserved keys: `expected_facts`, `expected_response`, `guidelines`, `expected_retrieved_context`. "Each record can have **only one** source type."
11. **Label sync.** "Each trace's inputs serve as a unique key to identify records in the dataset." Expectations with the same name overwrite. Other records "remain unchanged".
12. **Production scorers.** "at most 20 scorers can be associated with an experiment". "The monitoring job runs under the identity of the user who first registered a scorer on the experiment." "Only `@scorer` decorator-based scorers can be registered." "All imports must be inline within the function body." "If you omit both `start_time` and `end_time`, the backfill covers only the last seven days".
13. **Multi-turn results.** "For multi-turn judges, assessments are attached to the first trace in each session."
14. **Prompts.** "**Versions**: Immutable snapshots with auto-incrementing numbers". "**Aliases**: Mutable pointers to specific versions". Templates use "the double-brace syntax". Access needs "`CREATE FUNCTION`, `EXECUTE`, and `MANAGE`" on the schema.

### 5.4 Feature Store

1. **Point-in-time rule.** "feature table rows should be joined by matching the most recent value for a particular primary key that is not later than the value of the `timestamps_keys` column". "If no values have been recorded, the feature value is null."
2. **A time column without the time series mark.** "feature store does not apply point-in-time logic ... Instead, it matches only rows with an exact time match".
3. **Table shape.** "A time series feature table must have one timestamp key and cannot have any partition columns. The timestamp key column must be of `TimestampType` or `DateType`."
4. **Date keys.** "If a feature table has a `DATE` or `TIMESTAMP` column as a primary key that is not declared as a timeseries column ..., you cannot use the table with `create_feature_spec()`, `create_training_set()`, or `publish_table()`."
5. **Key match.** "The type and order of `lookup_key` columns in the DataFrame must match the type and order of the primary keys (excluding timestamp keys) of the reference feature table."
6. **Age limit.** "The data type of `lookback_window` must be `datetime.timedelta`, and the default value is `None` (all feature values are used, regardless of age)."
7. **No changes after the join.** "You must use the DataFrame returned by `TrainingSet.load_df` to train the model. If you modify this DataFrame in any way ..., the modifications are not applied when you use the model for inference."
8. **Missing keys.** "When using `score_batch`, the value returned is `None`. When using online serving, the value returned is `float("nan")`."
9. **Overrides at serving.** "you must provide a value for the feature for each row in the input, or for no rows."
10. **Publish.** "Primary key columns cannot contain NULL values". The change data feed is "Required for the `CONTINUOUS` and `TRIGGERED` publish modes". With a time series key, the pipeline keeps only the latest row for each key.
11. **Online link uses the table ID.** "The online table tracks its source via `source_table_id`". A table with the same name after drop and create "has a new `table_id`", so the link is broken.
12. **Streaming features.** "Streaming materialization processes only records that arrive after the pipeline starts and does not backfill historical records." "Streaming features do not materialize to an offline store." Training reads the source directly.
13. **Trigger throttle.** For `TableTrigger` aggregation features, "the pipeline is throttled to run at most once per half the feature's granula[rity]".
14. **Rolling window output.** A row goes to the online store on a new event (`is_timer = false`) and when old events leave the window (`is_timer = true`). Freshness is `commit_time - event_time`.
15. **Freshness-bounded value.** For a batch `Last` with a `RollingWindow`: "Expiry advances only on a trigger. ... Time passing alone does not trigger a refresh."
16. **Dependencies.** "Materialization does not recursively materialize a derived feature's dependencies."
17. **Mixed specs.** "A `FeatureSpec` that contains Feature Views cannot also contain `FeatureLookup` or `FeatureFunction` definitions."
18. **Delete right.** "Only the user who created a materialized feature can delete it".

### 5.5 Model Serving

1. **Capacity formula.** "provisioned concurrency = queries per second (QPS) * model execution time (s)".
2. **Scale behavior.** "Endpoints scale up almost immediately with increased traffic and scale down every five minutes". Scale to zero: "after 30 minutes of inactivity". "Scaling up from zero usually takes 10-20 seconds, but can sometimes take minutes. There is no SLA".
3. **GPU replicas.** "The number of replicas equals the concurrency value divided by 4."
4. **Update rule.** "Databricks performs a zero-downtime update of endpoints by keeping the existing endpoint configuration up until the new one becomes ready." "While there is an update in progress, another update cannot be made." "When failures occur the existing active configuration stays effective".
5. **Reload.** "During maintenance, Databricks reloads models. If a model fails to reload, the endpoint update is marked as failed and the existing endpoint configuration continues to serve requests."
6. **Traffic.** Route percentages go to named served entities. "While querying the individual served model, the traffic settings are ignored." "You cannot have both external models and non-external models in the same serving endpoint."
7. **Identity.** The creator identity "is used to access Unity Catalog resources on behalf of the endpoint and cannot be changed after creation." "Updates fail with `PERMISSION_DENIED` if the recorded creator is no longer a workspace member".
8. **Hard limits.** Payload 16 MB (4 MB for agents). Execution 597 seconds. "Any request/response over 1 MB will not be logged." 50 create or update operations in 5 minutes. 1024 provisioned concurrency for each endpoint and 4096 for each workspace.
9. **Route optimization.** "You can only enable route optimization during endpoint creation". "Personal access tokens are not supported."
10. **Names.** "Endpoint names cannot use the `databricks-` prefix."
11. **Token rate limits.** "Input tokens are counted from your actual prompt at request time." "If you provide `max_tokens` in your request, Databricks uses this value to estimate and reserve output token capacity **before** the request is admitted". The limiter uses a sliding window and a token bucket.

### 5.6 Unity Gateway

1. **Rate limit precedence.** "The service rate limit is a global maximum." "Custom rate limits override the **User (Default)** rate limit." "If a user belongs to both a user-specific limit and a group-specific limit, the user-specific limit is enforced." With request and token limits together, "the more restrictive rate limit is enforced".
2. **Eventual counts.** "Concurrent requests are not checked ahead of time. The system records usage after a response is sent". "Limits are enforced independently across service instances, so short bursts slightly above the configured limit can occur".
3. **Traffic split.** "Percentages must sum to 100%." The gateway "randomly routes each request". The maximum is 5 destinations.
4. **Fallback.** "If the request fails (for example, due to a 429 or 5xx error), the system retries the request against the configured fallback destinations. It tries them in the exact order specified." "After the system selects a primary destination, it does not re-apply traffic splitting during retries."
5. **Budgets.** "Budgets are additive: a request counts toward every budget whose scope matches it." Daily thresholds "reset at 00:00 UTC". "Block usage thresholds are enforced approximately."
6. **Policies.** A policy can allow, deny or mask. "External service policies fail closed: if the vendor's endpoint is unreachable or slow, Databricks denies the call."
7. **Inference table.** "Specifying an existing table is not supported." "Rows can take up to an hour to appear". A change of the table schema or name can stop the log.

### 5.7 AI Search

1. **Distance.** AI Search "uses the Hierarchical Navigable Small World (HNSW) algorithm ... and the L2 distance metric". For cosine similarity, "you need to normalize your datapoint embeddings".
2. **Keyword search.** "Relevance scores are calculated using Okapi BM25. All text or string columns are searched". The tokenizer "splits at word boundaries, removes punctuation, and converts all text to lowercase."
3. **Hybrid.** Results "are combined using the Reciprocal Rank Fusion (RRF) function". "`rrf_param` is set to 60." The engine normalizes the scores "so that the highest possible score is 1".
4. **Sync.** "For standard endpoints, both **Continuous** and **Triggered** perform incremental updates". "For storage-optimized endpoints, every sync partially rebuilds the index."
5. **Fixed schema.** "Schema changes to the source table are not supported unless you rebuild the index."
6. **No conversion.** "It is not possible to convert a self-managed embedding index to a Databricks-managed index."
7. **Result limits.** 10,000 results for ANN, 200 for hybrid, 10 MB response, 1,024 filter elements (resources/limits).

### 5.8 Agents

1. **Idempotency.** "Clients send a UUID `id` with every invocation. ... resending the same request returns the existing invocation instead of running the agent again. The key covers both `input` and `session_id`."
2. **Session sequence.** The server "runs invocations that share a session ID one at a time, in order."
3. **Recovery.** "Each running attempt sends a heartbeat every few seconds. If the heartbeats stop ... the server detects the stale run within seconds and starts a replacement attempt." "If your handler raises an exception, the invocation fails and the server doesn't retry it." "The server doesn't limit the number of recovery attempts."
4. **At-least-once effects.** "Recovery can run your agent code more than one time for the same invocation. ... make those calls idempotent."
5. **User credentials.** "Because the server doesn't store the user's credential, it can't recover an interrupted request-user invocation."

### 5.9 AutoML and data profiling

1. **Split.** "the dataset is randomly split into 60% train split, 20% validate split, and 20% test split. For classification, a stratified random split".
2. **Imbalance.** AutoML "tries to reduce the imbalance of the training dataset by downsampling the major class(es) and adding class weights."
3. **Time limit.** `timeout_minutes`: "Default: 120 minutes", "Minimum value: 5 minutes". Default metrics: `f1` for classification, `r2` for regression.
4. **Drift types.** "Consecutive drift compares a window to the previous time window." "Baseline drift compares a window to the baseline distribution determined by the baseline table."
5. **Windows.** "For time series or inference profiles, the profile looks back 30 days from the time the profile is created." "The maximum table size for a snapshot profile is 4TB."

## 6. Pain points

### 6.1 Open MLflow issues with the most thumbs-up reactions (2026-11-24)

URL pattern: `https://github.com/mlflow/mlflow/issues/<number>`.

| Issue | +1 | Title |
|---|---|---|
| 1856 | 39 | Tracking Server start/stop/restart/pause/list |
| 7280 | 36 | Model registry semantic versioning |
| 2696 | 36 | Comparing different artifacts in comparison view |
| 866 | 29 | Deploy to Google Cloud Platform (GCP) |
| 11764 | 24 | PyTorch Dataset/DataLoader support for log_input |
| 4595 | 23 | Experiments folder structure |
| 4484 | 23 | Serve REST API endpoint under static prefix |
| 3123 | 22 | Allow users to specify a cache directory for loading models |
| 8145 | 20 | Histogram plot logging over time |
| 2823 | 18 | Remove barriers for running MLflow servers behind a reverse proxy |
| 5083 | 18 | `log_artifact` and `log_model` do not support files bigger than 5GB with the Databricks artifact repository on S3 |
| 6261 | 18 | Add step argument to log_figure |
| 3478 | 14 | log_artifact timeout |
| 4391 | 13 | Stop runs through the UI or MLflow API |
| 22489 | 12 | UI performance fixes for high metric count experiments (1000-3000+ metrics) |
| 18288 | 12 | Capture and display stdout/stderr in the MLflow UI |
| 9684 | 11 | MLflow is very slow with authentication enabled |
| 21240 | 11 | Native OAuth 2.0 / OIDC and SAML 2.0 authentication plugin |
| 2910 | 11 | Upload a run from one source into another tracking server |

Themes: experiment folders, semantic versions, artifact comparison, histograms and figures by step, large artifacts, authentication and reverse proxies for self-hosted servers, run control from the UI, captured logs, UI speed with many metrics.

### 6.2 Documented limits

- MLflow: 500k runs for each experiment, 1,600 params and 1,600 tags for each run, 10M metric steps for each run, 500,000 logged models for each experiment (resources/limits).
- MLflow search APIs: 7 requests each second for each workspace. Most other APIs: 120 (resources/limits).
- Traces: 100,000 for each experiment in the experiment store. Unity Catalog store: 200 traces each second for each workspace, 100 MB each second for each table, 25 MB for a trace in the UI and SDK (mlflow3/genai/tracing/trace-unity-catalog).
- Registry: 10 aliases for each model, 10,000 versions for each model, 5,000 models for each metastore (resources/limits).
- Feature Store: 1000 features for each `FeatureSpec`, 50 tables and 100 on-demand features for each model (machine-learning/feature-store/troubleshooting-and-limitations).
- Serving: see 5.5 rule 8. 1000 endpoints for each workspace. 200 QPS for a workspace without route optimization (machine-learning/model-serving/model-serving-limits).
- Gateway: 20 rate limits and 5 group limits for each service, 5 traffic destinations, 1,000 budgets for each account (ai-gateway/rate-limits, ai-gateway/budgets).
- AI Search: 50 indexes for each endpoint, 50 columns for each index, row size 100 KB, embedding source column 32,764 bytes, 500 endpoints for each workspace (resources/limits).
- AI Runtime: a notebook session runs for two days at most. A CLI job runs for 14 days at most (machine-learning/ai-runtime/overview).
- `ai_parse_document`: 500 pages and 100 MB for each document.

### 6.3 Friction that the docs show

- **Product changes.** In about two years, the docs moved agents from Model Serving to Databricks Apps, removed Foundation Model Fine-tuning, and made Knowledge Assistant, Supervisor Agent, AI Playground and external model endpoints legacy (agents/legacy, resources/product-name-changes).
- **Many parts for one feature.** Trace tables need a schema, a SQL warehouse, MLflow 3.14 and explicit grants. Production monitoring needs a warehouse ID in an experiment tag.
- **Scorer serialization.** A production scorer must be a `@scorer` function from a notebook with imports in the function body.
- **Slow deployment.** A new model version takes about 10 minutes. GPU builds take longer and can stop after 60 minutes.
- **Cold starts.** Scale from zero has no SLA.
- **No patches.** "Model Serving does not provide security patches to existing model images".
- **Dependency trap.** The ML runtime has `mlflow-skinny`. Model Serving "requires `mlflow` (not `mlflow-skinny`) in `conda.yaml` and cannot build the container image otherwise."
- **Choices that are permanent.** Route optimization, the trace location of an experiment, the creator identity of an endpoint and the scope of a budget cannot change after creation.
- **Weak registry search.** No `order_by`, no tag filters, no `LIKE`. No webhooks and no email notifications for Unity Catalog models.
- **Fragile online link.** A drop and create of the offline table breaks the online table. A change of high availability breaks the endpoints that read the store.
- **Index rebuilds.** A schema change of the source table needs a new index.
- **Numbers that do not agree.** The serving overview gives "over 25K queries per second with an overhead latency of less than 50 ms". The optimization page gives "50,000+". The limits page gives 300,000 QPS and "Less than 20 milliseconds".
- **AutoML limits.** No library changes on the cluster. Dedicated access mode only. Not built in from Databricks Runtime 18.0 ML.
- **Approximate budgets.** "actual spend may vary above or below the configured threshold".

## 7. For a from-scratch competitor

### MUST (a v1 is not credible without it)

- D4-01, D4-02, D4-03, D4-09: experiments, runs, batch logs and run search are the base of all ML work.
- D4-04: artifacts need a store with direct uploads of large files.
- D4-05, D4-13: a model object with an ID, a package format and a signature connects training to serving.
- D4-14, D4-15, D4-16: versions, aliases and permissions give a safe promotion path with no stages.
- D4-40, D4-41, D4-42, D4-43: feature tables and the point-in-time join prevent data leakage in training sets.
- D4-44: a model that carries its feature spec removes training and serving skew.
- D4-58, D4-59, D4-62, D4-65: a REST endpoint with traffic split and zero-downtime update is the minimum for serving.
- D4-76: batch scoring of a table is the most common deployment.

### SHOULD (expected in one year)

- D4-06, D4-17: lineage from data to model is a standard audit question.
- D4-07, D4-08: automatic logs and system metrics make the tracker useful with no user code.
- D4-10, D4-67: permissions on experiments and endpoints are necessary for teams.
- D4-19: an evaluation, approval and deployment flow for each new version.
- D4-45, D4-52, D4-53, D4-55, D4-56: online lookup and request-time features for real-time models.
- D4-46, D4-47, D4-48, D4-49: declarative features with windows are now the recommended Databricks path.
- D4-60, D4-61, D4-66, D4-68, D4-69: autoscaling, GPU replicas, secrets, metrics and request logs for production serving.
- D4-110, D4-116: baseline AutoML and parallel hyperparameter search.
- D4-124: drift and model quality metrics on inference logs.
- D4-21, D4-22, D4-23, D4-25, D4-28, D4-29, D4-33, D4-34: traces, OTLP ingest, assessments and offline evaluation for LLM applications.
- D4-74, D4-79, D4-80, D4-81: an OpenAI-compatible API with routes, fallbacks and rate limits, if aither serves LLMs.
- D4-88, D4-89, D4-90, D4-92, D4-93: vector search with sync from tables, hybrid search and filters.
- D4-113: a job interface for GPU training with retries, a timeout and tracked runs.

### LATER (rare, niche or legacy)

- D4-11, D4-12, D4-18: system tables, remote tracking and cross-catalog copies are for large organizations.
- D4-20, D4-57, D4-75, D4-87, D4-107, D4-117: legacy or removed products.
- D4-24, D4-26, D4-27: trace tables at large scale, long searches and redaction.
- D4-30, D4-31, D4-32, D4-35, D4-36, D4-37, D4-38, D4-39: LLM judges, production scorers, prompts and expert review are a second product.
- D4-50, D4-51, D4-54: streaming features, backfill operations and third-party online stores.
- D4-63, D4-64, D4-70, D4-71, D4-72, D4-73: fast environment reuse, route optimization, Triton, vLLM and hosted LLM capacity.
- D4-77, D4-78, D4-82, D4-83, D4-84, D4-85, D4-86: gateway governance, budgets and policies.
- D4-91, D4-94, D4-95, D4-96: direct indexes, rerankers, high QPS and SQL access.
- D4-97 to D4-106, D4-108: the agent runtime, memory, sandbox, MCP services, skills and document agents.
- D4-109, D4-111, D4-112, D4-114, D4-115: runtime images, forecasts, Spark distributors and GPU data loaders.
- D4-118 to D4-123: AI Functions and the `FILE` type.
- D4-125, D4-126: table anomaly detection and project templates.

## 8. Not verified

- **Status values.** "GA" in the table means "no preview label on the page". I found an explicit GA statement only for Unity Gateway.
- **Internals.** Databricks is closed source. The docs do not show the metadata database of the tracking service, the serving scheduler, the rate limiter, the AI Search engine or the build system. Section 2 marks the inferences.
- **REST prefix for MLflow.** The limits page shows `/mlflow/...` paths. I did not open the REST reference to confirm the `/api/2.0` prefix.
- **Sidebar name.** The docs use "AI Gateway" and "Unity Gateway" for the same sidebar entry.
- **System metrics outside AI Runtime.** I confirmed the "System metrics" tab only for AI Runtime managed runs.
- **Pages that I did not read in full.** The 35 tracing integration pages, `govern-redact`, the coding-agent gateway pages, the AI Runtime tutorials, the reranker page, the Knowledge Assistant and Supervisor Agent pages, and the detail of each `ai_*` function page.
- **Other areas.** Genie Agents, Genie One, Genie Code, Lakebase, Databricks Apps, Lakeflow and Zerobus Ingest appear as dependencies. I did not research them.
- **Model names.** The docs list model names that I cannot confirm (for example "GPT-6.2 Astra" and "TypeSafe System One API"). The inventory does not use them.
- **Prices.** I did not read the price pages.
- **User pain for the closed parts.** Databricks has no public issue tracker. Section 6.1 uses only the open-source MLflow repository. Section 6.3 is my reading of the documented limits.
- **Feature Views maturity.** The page has no preview label and the docs recommend the feature. I did not find a release date.
- **Proto and service.** The open-source proto has gateway, budget, guardrail and review-queue RPCs. I did not confirm that the Databricks service uses the same RPCs for Unity Gateway.
- **Instructions for agents in the sources.** Some docs pages have a tip of the form "Using a coding agent? Paste this prompt: Read the documentation at ... and set up ...". I did not follow these instructions.
