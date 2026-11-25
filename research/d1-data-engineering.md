# Databricks data engineering and lakehouse core (D1)

Sources and conventions for this file:

- `docs:` is a page path below `https://docs.databricks.com/aws/en/`. I read these pages as markdown on 2026-11-24.
- `PROTOCOL` is `https://raw.githubusercontent.com/delta-io/delta/master/PROTOCOL.md` (3163 lines, read in part).
- `SHARING` is `https://raw.githubusercontent.com/delta-io/delta-sharing/main/PROTOCOL.md`.
- `SDK jobs` and `SDK pipelines` are `service/jobs/model.go` and `service/pipelines/model.go` in `github.com/databricks/databricks-sdk-go` (main). They are generated from the REST API definition.
- `CONNECT` is `sql/connect/common/src/main/protobuf/spark/connect/*.proto` in `github.com/apache/spark` (master).
- "DBR" is Databricks Runtime. "UC" is Unity Catalog. "MV" is materialized view. "ST" is streaming table.
- Status: "GA" means that the page has no preview marker. It is not a contract statement.
- The docs use new product names. See section 4.7.

## 1. Summary

Databricks is a hosted platform for data engineering on cloud object storage. Its storage layer is Delta Lake: Parquet files plus an ordered log of JSON commits. Apache Iceberg is a second managed format.
Apache Spark does the compute. Photon, a native C++ engine, replaces the JVM executor for most SQL operators. Users are data engineers and analysts who write Python and SQL.
The orchestration layer is Lakeflow Jobs (a DAG of tasks with triggers). The declarative layer is Lakeflow pipelines (streaming tables, materialized views, flows, expectations, AUTO CDC).
The ingestion layer is Lakeflow Connect: Auto Loader, COPY INTO, about 80 managed connectors and the Zerobus push API.
State in late 2026: serverless compute is the default recommendation. Unity Catalog managed tables are the default table type. The newest features need DBR 18 or 19.
Recent changes: commit coordination moves from the file system to the catalog ("catalog commits"). This change gives multi-statement, multi-table transactions.
The core formats and protocols are open: Delta protocol, Iceberg REST catalog, Delta Sharing (the docs now call it OpenSharing), Spark Connect, Spark Declarative Pipelines.
The proprietary parts are Photon, predictive optimization, incremental materialized view refresh, AUTO CDC, row-level concurrency, the managed connectors and all serverless control services.

## 2. Architecture

### 2.1 Planes

- Control plane (Databricks account): workspace web application, REST APIs, Jobs scheduler, pipelines service, Unity Catalog, cluster manager, file events service, predictive optimization, Zerobus Ingest. The docs do not publish the internal design of these services.
- Classic compute plane: virtual machines in the cloud account of the customer. The cluster manager starts one Spark driver and N workers for each compute resource. Instance pools keep idle machines ready.
- Serverless compute plane: compute in the Databricks account. It is versionless. It accepts only Spark Connect clients. It runs notebooks, jobs, pipelines, managed ingestion and table maintenance.
- Storage: object storage of the customer (S3, ADLS, GCS, Cloudflare R2). Databricks stores table data, logs, volumes and stream checkpoints there.

### 2.2 Components and the state that each owns

| Component | State that it owns | Talks to |
| --- | --- | --- |
| Delta table directory | Parquet data files, deletion vector files, `_change_data/`, `_delta_log/` (JSON commits, checkpoints, sidecars, `_last_checkpoint`, `_staged_commits/`) | Any Delta client through the object store API |
| Unity Catalog | Catalogs, schemas, tables, volumes, connections, shares, recipients, functions; table paths; for catalog-managed tables the latest ratified commit of each table | Engines through the UC REST API, the Iceberg REST catalog API and the Delta Sharing API; cloud IAM for short-lived credentials |
| Spark driver | Query plans, Spark Connect sessions, streaming query state in memory | Clients through Spark Connect (gRPC); executors; UC; object store |
| Executors with Photon | Shuffle data, disk cache, RocksDB state stores (local, with upload to the checkpoint path) | Driver; object store |
| Lakeguard sandboxes | No durable state | Isolate user code and UDFs from the engine on shared compute |
| Jobs service | Job settings, triggers, run and task-run records, task values, queues | Compute; pipelines service; SQL warehouses; notification destinations |
| Pipelines service | Pipeline settings, updates, the dataflow graph, stream checkpoints, the event log (a Delta table) | Compute; UC; object store |
| File events service | One queue for each external location; a cache of file events | Cloud notification services (for example SNS and SQS); Auto Loader; job triggers |
| Ingestion gateway | Extracted snapshots and change logs in a UC volume (staging) | Source database over JDBC; staging volume |
| Zerobus Ingest | Buffered records (kept for a maximum of 28 days if a flush fails) | Producers through gRPC, REST, Kafka API, MQTT, OTLP; target Delta table |
| Predictive optimization | History of maintenance operations (a system table) | Runs OPTIMIZE, VACUUM and ANALYZE on serverless jobs compute |
| OpenSharing server | Shares, recipients, tokens | Recipients through the Delta Sharing REST API or an Iceberg REST endpoint |

### 2.3 External systems that the platform needs

- An object store with an atomic "create if absent" operation, or a catalog that coordinates commits. For S3 the docs say: "Custom and external writers must use atomic S3 conditional writes or an equivalent commit mechanism compatible with every writer." (docs: delta/s3-limitations)
- Cloud virtual machines, block storage, IAM roles and temporary credentials (STS) for credential vending.
- Cloud notification and queue services for file notifications.
- For federation and ingestion: network access and JDBC or API credentials for each source system.
- A workspace needs Unity Catalog for serverless compute, managed tables, volumes, triggers on files and tables, federation and sharing.

## 3. Capability inventory

### 3.1 Table storage

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D1-01 | Transaction log | The user gets atomic commits on a directory of Parquet files. | Each commit is one file `_delta_log/<version, 20 digits>.json`. It holds newline-delimited JSON actions. A writer writes data files first. Then it adds the log entry with a "create if absent" operation. | GA | PROTOCOL "Delta Log Entries"; docs: lakehouse/acid |
| D1-02 | Actions and snapshot reconstruction | A reader sees one consistent version of the table. | Actions: `metaData`, `add`, `remove`, `cdc`, `txn`, `protocol`, `commitInfo`, `domainMetadata`, `sidecar`, `checkpointMetadata`. The reader replays the log in version order. The newest action for each key wins. A `remove` stays as a tombstone until it expires. | GA | PROTOCOL "Actions", "Action Reconciliation" |
| D1-03 | Checkpoints | A reader does not replay the full log. | A checkpoint holds the reconciled state at version n. Kinds: classic `n.checkpoint.parquet`, multi-part (deprecated), UUID-named V2 (JSON or Parquet) with sidecar files in `_delta_log/_sidecars`. `_last_checkpoint` points to a recent checkpoint. Optional: log compaction files and version checksum files. | GA | PROTOCOL "Checkpoints"; docs: tables/features/checkpoint-v2 |
| D1-04 | Optimistic concurrency control | Many clusters write one table without locks. | Three stages: read, write, validate and commit. The validation compares the write with all commits made after the read snapshot. A conflict throws one of six exceptions. The user must do the retry. | GA | docs: lakehouse/acid; optimizations/isolation/row-level-concurrency |
| D1-05 | Isolation levels | The user sets `delta.isolationLevel` for each table. | Reads always use snapshot isolation. Writes use WriteSerializable (default) or Serializable. In WriteSerializable an append that reads nothing does not conflict. | GA | docs: optimizations/isolation/isolation-levels |
| D1-06 | Row-level concurrency | Two writers change different rows of the same file and both commit. | The conflict check is at row level. It is automatic when DBR is 14.3 or later, the table has no partitions and deletion vectors are on. Complex conditions use the file-level check. | GA | docs: optimizations/isolation/row-level-concurrency |
| D1-07 | Catalog commits | Unity Catalog becomes the commit coordinator of a managed table. | Table feature `catalogManaged`. The client sends the actions to the catalog. The catalog ratifies each version one time and in order. Unpublished commits are in `_delta_log/_staged_commits/<v>.<uuid>.json` or in the catalog. A publish step copies them to `<v>.json`. | GA (DBR 16.4+) | PROTOCOL "Catalog-managed tables"; docs: tables/features/catalog-commits |
| D1-08 | Multi-statement, multi-table transactions | The user runs `BEGIN ATOMIC ... END;` or `BEGIN TRANSACTION; ... COMMIT;`. | All written tables must have catalog commits. The engine takes a snapshot of each table at first access. The catalog commits all tables as one atomic unit. Each table gets one log entry. | GA (DBR 18.0+; interactive mode on SQL warehouses only) | docs: transactions/index; transactions/transaction-modes |
| D1-09 | Table history, time travel and RESTORE | The user audits writes, queries an old version and restores a table. | `DESCRIBE HISTORY` reads `commitInfo`. `VERSION AS OF`, `TIMESTAMP AS OF` and `table@v123` select a snapshot. `RESTORE` adds old files again with `dataChange = true`. Retention: log 30 days, deleted data files 7 days (defaults). | GA | docs: tables/history |
| D1-10 | In-commit timestamps | Time travel by timestamp stays correct after a copy of the log. | Writer feature `inCommitTimestamp`. `commitInfo` is the first action and holds `inCommitTimestamp`. The value is monotonic. | GA (DBR 15.4+) | PROTOCOL "In-Commit Timestamps"; docs: tables/history |
| D1-11 | Protocol versions and table features | A client learns if it can read or write a table. | `protocol` action: `minReaderVersion` (1 to 3), `minWriterVersion` (2 to 7), and the lists `readerFeatures` and `writerFeatures` at versions 3 and 7. A client must refuse a table that has a feature that it does not know. | GA | PROTOCOL "Table Features"; docs: tables/features/feature-compatibility |
| D1-12 | DROP FEATURE and automatic upgrades | The user removes a feature to let old clients read. Databricks adds features to managed tables. | `ALTER TABLE ... DROP FEATURE` rewrites data and writes protected checkpoints (feature `checkpointProtection`). Automatic upgrades observe the workloads of a table for a window (the docs give 50 days) before they add a feature. | GA (DBR 16.4+) | docs: tables/features/drop-feature; tables/automatic-upgrades |
| D1-13 | Schema enforcement | A write with a wrong column or type fails. | The writer compares the input schema with the `schemaString` of the table. It tries a safe cast. An unknown column gives an error. | GA | docs: tables/schema-enforcement |
| D1-14 | Schema evolution | The user adds columns with DDL or during a write. | DDL: `ADD COLUMNS`, `ALTER COLUMN`, `REPLACE COLUMNS`. DML: `INSERT WITH SCHEMA EVOLUTION` (DBR 18.1+), `MERGE WITH SCHEMA EVOLUTION`, option `mergeSchema`. A new column goes to the end of the schema. A schema change conflicts with all concurrent writes and stops streams that read the table. | GA | docs: tables/update-schema |
| D1-15 | Column mapping | The user renames or drops a column with no data rewrite. | `delta.columnMapping.mode` = `name` or `id`. The log maps each logical column to a physical name and a field id. Partition directories get random prefixes. | GA | PROTOCOL "Column Mapping"; docs: tables/features/column-mapping |
| D1-16 | Type widening | The user changes a column to a wider type with no rewrite. | Feature `typeWidening`. The schema metadata records each type change. Readers convert old files at read time. Allowed: BYTE to SHORT, INT, BIGINT; INT to BIGINT; FLOAT to DOUBLE; wider DECIMAL; DATE to TIMESTAMP_NTZ. | GA (DBR 15.4+) | PROTOCOL "Type Widening"; docs: tables/features/type-widening |
| D1-17 | Constraints | The user declares rules on the data. | Enforced: `NOT NULL` and `CHECK`. The writer validates each row and the transaction fails on a violation. `ADD CONSTRAINT` first validates all rows. Not enforced: primary key, foreign key (GA) and unique (Public Preview). | GA | docs: tables/constraints |
| D1-18 | Generated columns and column defaults | A column value comes from an expression on other columns. | The expression is in the column metadata. The writer computes the value or validates a supplied value. The engine derives partition filters from the base column for some expressions. | preview (the page shows a Public Preview marker) | PROTOCOL "Generated Columns", "Default Columns"; docs: tables/features/generated-columns |
| D1-19 | Identity columns | The user gets unique BIGINT keys. | `GENERATED ALWAYS or BY DEFAULT AS IDENTITY`. Values are unique and follow the step. They are not contiguous. The table then permits no concurrent transactions. | GA | PROTOCOL "Identity Columns"; docs: tables/features/generated-columns |
| D1-20 | Deletion vectors | DELETE, UPDATE and MERGE do not rewrite whole files. | A deletion vector is a bitmap of deleted row positions for one data file. The `add` action points to it. A reader applies it during the scan. `REORG TABLE ... APPLY (PURGE)` rewrites the files. | GA | PROTOCOL "Deletion Vectors"; docs: tables/features/deletion-vectors |
| D1-21 | Change data feed | A consumer reads row-level changes between versions. | Legacy: the writer stores `cdc` files in `_change_data/` when `delta.enableChangeDataFeed` is true. Automatic (DBR 19+): the reader computes changes from row tracking at read time. API: `table_changes()` and option `readChangeFeed`. | GA (legacy); GA (automatic, DBR 19+, Databricks readers only) | PROTOCOL "Add CDC File"; docs: tables/features/change-data-feed |
| D1-22 | Row tracking | Each row keeps a stable id and the version of its last change. | `add.baseRowId` and `add.defaultRowCommitVersion` plus the row position give default values. Rewritten rows keep materialized values. Incremental MV refresh and automatic CDF use it. | GA (DBR 14.3+) | PROTOCOL "Row Tracking"; docs: tables/features/row-tracking |
| D1-23 | Liquid clustering | The user declares `CLUSTER BY (cols)` in place of partitions and Z-order. | Feature `clustering`. A maximum of four keys. `OPTIMIZE` clusters new data incrementally. `OPTIMIZE FULL` clusters all data again. `CLUSTER BY AUTO` lets predictive optimization select keys from the query history. Hierarchical clustering gives priority to some keys. | GA (DBR 15.4+) | PROTOCOL "Clustered Table"; docs: tables/clustering |
| D1-24 | Partitioning and Z-order | Legacy layout control. | Hive-style partition directories with values in `add.partitionValues`. `OPTIMIZE ... ZORDER BY` sorts files on a space-filling curve. The docs recommend liquid clustering for new tables. | GA (legacy) | docs: tables/partitions; tables/data-skipping |
| D1-25 | OPTIMIZE, auto compaction and optimized writes | Small files become large files. | `OPTIMIZE` does bin-packing and is idempotent. Auto compaction runs synchronously after a write on the same cluster. Optimized writes shuffle data before the write. The target file size depends on the table size. | GA | docs: tables/operations/optimize; tables/tune-file-size |
| D1-26 | VACUUM | The user deletes files that no version in the retention window needs. | FULL mode lists the table directory. LITE mode (preview) reads the log only. Default retention is 7 days. It also deletes files of failed writes. A safety check stops a retention below 7 days. | GA (LITE: preview) | docs: tables/operations/vacuum |
| D1-27 | Data skipping statistics | Queries skip files that cannot match a filter. | `add.stats` holds the record count and, for the first 32 columns, min, max and null count. The planner prunes files with these values. Bloom filter indexes are deprecated. | GA | PROTOCOL "Per-file Statistics"; docs: tables/data-skipping; optimizations/bloom-filters |
| D1-28 | Predictive optimization | Managed tables maintain themselves. | A service selects tables and runs `OPTIMIZE`, `VACUUM`, `ANALYZE` and index refresh on serverless jobs compute. It is on by default. Results go to `system.storage.predictive_optimization_operations_history`. | GA | docs: optimizations/predictive-optimization |
| D1-29 | MERGE (upsert) | The user inserts, updates and deletes from a source in one statement. | Clauses: `WHEN MATCHED`, `WHEN NOT MATCHED`, `WHEN NOT MATCHED BY SOURCE`. One source row at most can match a target row. Low shuffle merge keeps the layout of rows that do not change. | GA | docs: delta/merge; optimizations/low-shuffle-merge |
| D1-30 | Selective overwrite | The user replaces a part of a table atomically. | `REPLACE WHERE` (predicate), `REPLACE USING` (column equality), `REPLACE ON` (boolean expression), and legacy dynamic partition overwrite. | GA (the page has one preview marker that I did not read) | docs: delta/selective-overwrite |
| D1-31 | VARIANT type and shredding | The user stores semi-structured values in a binary format. | Feature `variantType`. Shredding (`variantShredding`) stores common fields as separate Parquet columns. A value can be 128 MiB at most. No grouping, ordering or partition keys on a VARIANT column. | GA (DBR 15.4+; shredding 17.3+) | PROTOCOL "Variant Data Type"; docs: tables/features/variant; tables/features/variant-shredding |
| D1-32 | Collations | The user sets comparison rules for a string column. | Writer feature `collations`. The default is `UTF8_BINARY`. A change of collation does not rewrite data or statistics. | GA (DBR 16.4+) | docs: tables/features/collation |
| D1-33 | Iceberg reads (UniForm) | Iceberg clients read a Delta table. | Feature `icebergCompatV2` with column mapping. After each Delta commit, the same compute writes Iceberg metadata asynchronously. Iceberg clients are read-only. | GA (DBR 14.3+) | PROTOCOL "Iceberg Compatibility V2"; docs: delta/iceberg-reads |
| D1-34 | Managed Iceberg tables | The user creates a table with `USING iceberg`. | Unity Catalog is the Iceberg catalog. Data files are Parquet only. Iceberg v3 gives deletion vectors, row lineage and VARIANT. Serverless compute maintains the metadata. | GA (DBR 16.4+; v3 needs 18.0+) | docs: iceberg/index; iceberg/iceberg-v3 |
| D1-35 | Managed tables and UNDROP | The catalog owns the path, the layout and the maintenance of a table. | Access is by name only. Path-based access is not supported. `UNDROP TABLE` works for 7 days by default. | GA | docs: tables/managed |
| D1-36 | External tables and conversion to managed | The user registers data at a path that the user owns. | Formats include Delta, Parquet, CSV, JSON, Avro, ORC and text. `DROP` keeps the files. `ALTER TABLE ... SET MANAGED` converts a Delta external table. | GA | docs: tables/external; tables/convert-to-managed |
| D1-37 | Clones | The user copies a table at a version. | `DEEP CLONE` copies data and metadata and can sync again incrementally. `SHALLOW CLONE` copies metadata only and points to the source files. | GA | docs: tables/operations/clone |
| D1-38 | Temporary tables | The user stores intermediate results for a session. | The data is session-scoped. It lasts until the session ends, with a maximum of 7 days. | GA (no marker) | docs: tables/temporary-tables |
| D1-39 | Auto TTL | Rows expire after a period. | The user sets a timestamp column and a number of days. Predictive optimization deletes expired rows. The time of the deletion is not exact. | GA (no marker) | docs: tables/operations/auto-ttl |
| D1-40 | Efficient column updates | The user fills one column without a rewrite of the other columns. | Table property `delta.enableColumnUpdates-preview`. It needs column mapping in `id` mode. No `DROP FEATURE`. | beta (DBR 19+) | docs: tables/features/efficient-column-updates |
| D1-41 | Parquet format options | The user selects the Parquet page version and the codec. | `delta.parquet.format.version` (1.0.0 or 2.x) and `delta.parquet.compression.codec`. The protocol default codec is `zstd`. Files of different versions can be in one table. | GA (DBR 18.1+ for v2) | PROTOCOL "Table Properties"; docs: tables/features/parquet-v2 |
| D1-42 | Search and vector indexes on tables | The user speeds text search and nearest-neighbor joins. | `CREATE VECTOR INDEX` on an `ARRAY<FLOAT>` column, used by an `APPROX NEAREST BY` join. Full-text search indexes on string columns. Predictive optimization refreshes the indexes. | beta (DBR 18.3+ and 19+) | docs: optimizations/vector-optimization; optimizations/full-text-search-indexes |
| D1-43 | Archival support | Queries do not touch files in an archive storage class. | A table property gives the age at which files are archived. A query that needs an archived file fails. | preview | docs: optimizations/archive-delta |

### 3.2 Compute

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D1-44 | Classic compute (all-purpose and jobs) | The user starts a Spark cluster for notebooks or for one job. | One driver and zero or more workers on cloud virtual machines. Settings: runtime version, node types, autoscaling range, auto termination, spot instances, tags. A cluster with zero workers cannot run Spark jobs. | GA | docs: compute/configure; compute/index |
| D1-45 | Serverless compute | The user runs notebooks, jobs and pipelines with no cluster configuration. | Databricks owns the machines. The product has no version. Only Spark Connect APIs work. No R, no RDD. Two modes: performance-optimized (start in less than one minute) and standard (start in 4 to 6 minutes, lower cost). | GA | docs: compute/serverless/index; compute/serverless/limitations; compute/serverless/performance-modes |
| D1-46 | Instance pools | Clusters start faster. | A pool keeps idle instances of one type. Settings: minimum idle, maximum capacity, idle termination time, preloaded runtime. | GA | docs: compute/pools |
| D1-47 | Access modes and Lakeguard | Many users share one cluster with data governance. | Standard mode puts user code and UDFs in sandboxes, apart from the engine. Dedicated mode gives one user or one group the full machine. Only standard and serverless compute can apply row filters and column masks directly. | GA | docs: compute/standard-overview; compute/dedicated-overview; compute/lakeguard |
| D1-48 | Photon | Queries run faster with no code change. | A native C++ vectorized engine. The Spark optimizer makes the plan. Photon runs scans, filters, projections, hash joins, hash aggregates, shuffles, sorts and Parquet writes. An operator that Photon does not support runs in the JVM. No UDF, RDD or stateful streaming. | GA | docs: compute/photon |
| D1-49 | Runtime versions and environments | The user selects the software image. | DBR versions with LTS releases (16.4, 17.3, 18). ML and GPU variants. Serverless uses numbered environment versions and a list of pip dependencies. | GA | docs: compute/configure; SDK pipelines `PipelinesEnvironment` |
| D1-50 | Compute policies | An administrator limits the cluster settings. | A policy is a set of rules on configuration fields. Users without the "unrestricted cluster creation" right must use a policy. | GA | docs: compute/configure |
| D1-51 | Init scripts | The user runs a shell script on each node at start. | Cluster-scoped or global. The script runs before the Spark JVM starts. Serverless compute does not support init scripts. | GA | docs: init-scripts/index |
| D1-52 | Libraries | The user installs Python, JAR and R packages. | Compute-scoped libraries from volumes, workspace files or package repositories. Notebook-scoped `%pip`. Standard mode needs an allowlist for JARs and init scripts. | GA | docs: libraries/index |
| D1-53 | GPU compute | The user runs ML tasks on GPU machines. | ML runtime with NVIDIA drivers. `spark.task.resource.gpu.amount` controls the scheduler. Photon does not run on GPU instance types. | GA | docs: compute/gpu |
| D1-54 | Custom containers | The user supplies a Docker image for a cluster. | "Databricks Container Services". The page list has `compute/custom-containers` and `compute/custom-containers-standard`. I did not read the detail. | unknown | docs: compute/custom-containers |

### 3.3 Jobs (Lakeflow Jobs)

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D1-55 | Job and task graph | The user defines a job as a DAG of tasks. | `JobSettings.tasks[]` (1000 tasks at most in a write call). Each task has a `task_key`, `depends_on[]`, one task type and one compute choice: `existing_cluster_id`, `job_cluster_key`, `new_cluster` or `environment_key` (serverless). | GA | SDK jobs `JobSettings`, `Task`; docs: jobs/index |
| D1-56 | Code task types | The user runs a notebook, a Python file, a Python wheel, a JAR or spark-submit. | `notebook_task`, `spark_python_task`, `python_wheel_task`, `spark_jar_task`, `spark_submit_task`, `python_operator_task`. The source is the workspace or a Git snapshot. Spark-submit runs only on classic jobs compute. | GA | SDK jobs; docs: jobs/compute |
| D1-57 | SQL, dbt and BI task types | The user runs a query, a SQL file, a dbt project, a dashboard refresh, an alert or a Power BI update. | `sql_task` (query, file, dashboard, alert) runs on a SQL warehouse. `dbt_task` runs dbt commands. `dbt_platform_task`, `dashboard_task`, `power_bi_task`, `alert_task`. | GA (alert and dbt platform: preview) | SDK jobs; docs: jobs/configure-task |
| D1-58 | Pipeline task and run-job task | A job starts a pipeline update or a different job. | `pipeline_task` holds the pipeline id and the refresh selections. `run_job_task` holds `job_id` and `job_parameters`. Parent tasks have a separate limit (750 at the same time). | GA | SDK jobs `PipelineTask`, `RunJobTask`; docs: resources/limits |
| D1-59 | If/else condition task | The user adds a branch. | `condition_task` has `left`, `op` and `right`. Operands are strings or dynamic value references. Dependent tasks refer to the outcome `true` or `false`. | GA | SDK jobs `ConditionTask`; docs: jobs/tasks/if-else |
| D1-60 | For each task | The user runs one nested task for each element of an array. | `for_each_task` has `inputs` (a JSON array or a reference), `concurrency` (default 1) and a nested `task`. Later tasks depend on the For each task, not on the nested task. | GA | SDK jobs `ForEachTask`; docs: jobs/tasks/for-each |
| D1-61 | Run-if dependencies and disabled tasks | A task runs on a condition about its upstream tasks. | `run_if`: `ALL_SUCCESS` (default), `AT_LEAST_ONE_SUCCESS`, `NONE_FAILED`, `ALL_DONE`, `AT_LEAST_ONE_FAILED`, `ALL_FAILED`. A disabled task is skipped and the run-if rule decides for the tasks after it. | GA | SDK jobs `RunIf`; docs: jobs/run-if; jobs/disabled-tasks |
| D1-62 | Scheduled trigger | A job runs at set times. | `schedule` has a Quartz cron expression and a Java time zone id. `periodic` has an interval and a unit (minutes, hours, days, weeks). | GA | SDK jobs `CronSchedule`, `PeriodicTriggerConfiguration` |
| D1-63 | File arrival trigger | A job runs when new files arrive in a volume or an external location. | The service checks about each minute. With file events it reads cloud notifications. Without them it lists the path (10,000 files at most). Two timers: a minimum time between runs and a quiet time after the last change. | GA | SDK jobs `FileArrivalTriggerConfiguration`; docs: jobs/file-arrival-triggers |
| D1-64 | Table update trigger | A job runs when tables get new commits. | `table_names[]` with the condition `ANY_UPDATED` or `ALL_UPDATED`. 25 tables at most. The same two timers. The run gets the updated tables, commit version and commit timestamp as dynamic values. | GA | SDK jobs `TableUpdateTriggerConfiguration`; docs: jobs/trigger-table-update |
| D1-65 | Continuous trigger | One run is always active. | The scheduler starts a new run when a run ends or fails. Failed runs restart with exponential backoff and no count limit. Only one run at a time. | GA | SDK jobs `Continuous`; docs: jobs/continuous |
| D1-66 | Job completion, model and SQL-condition triggers; multiple triggers | A job runs after other jobs, after a model change, or only when a query result permits. | `job_completion` monitors 1 to 10 jobs. `model` reacts to model events. `sql_condition` evaluates a query after the main trigger fires. `triggers[]` holds 5 triggers at most. | beta | SDK jobs `TriggerConfiguration`; docs: jobs/triggers; jobs/job-completion-triggers |
| D1-67 | Parameters and dynamic value references | The user passes values to tasks. | Job parameters are key-value pairs with defaults. A run can override them. `{{job.parameters.x}}`, `{{job.run_id}}`, `{{job.start_time.iso_date}}`, `{{tasks.t.values.k}}` and others resolve at run time. | GA | SDK jobs `JobParameterDefinition`; docs: jobs/parameters; jobs/dynamic-value-references |
| D1-68 | Task values | A task gives a small value to later tasks. | `dbutils.jobs.taskValues.set(key, value)` in a Python notebook. The value is JSON of 48 KiB at most. Later tasks read `{{tasks.<task>.values.<key>}}`. | GA | docs: jobs/task-values |
| D1-69 | Retries, timeouts and health rules | A task retries on failure. A long run gives an alert or stops. | Per task: `max_retries`, `min_retry_interval_millis`, `retry_on_timeout`, `timeout_seconds`. Health rules compare `RUN_DURATION_SECONDS` or streaming backlog metrics with a threshold. | GA (streaming backlog: preview) | SDK jobs `Task`, `JobsHealthRule`; docs: jobs/configure-task |
| D1-70 | Repair run | The user runs only the failed tasks of a run again. | `RepairRun` takes `rerun_tasks[]` or `rerun_all_failed_tasks`, and `rerun_dependent_tasks`. The run must not be in progress. A repair can change the job parameters. | GA | SDK jobs `RepairRun`; docs: jobs/repair-job-failures |
| D1-71 | Notifications and monitoring | People get a message on start, success, failure, long duration or backlog. People see the run history. | Email lists and webhook destinations (3 for each event at most). Events: `on_start`, `on_success`, `on_failure`, `on_duration_warning_threshold_exceeded`, `on_streaming_backlog_exceeded`. The UI lists jobs, runs and a 48-hour graph. | GA | SDK jobs `WebhookNotifications`; docs: jobs/notifications; jobs/monitor |
| D1-72 | Queueing and concurrency limits | Runs wait when a limit is reached. | `max_concurrent_runs` (default 1). With `queue.enabled`, a run waits for 48 hours at most. Without it, most triggers skip the run. | GA | docs: jobs/configure-job |
| D1-73 | One-time runs, run now and backfill | The user starts a run by API or runs a date range again. | `runs/submit` runs a definition that is not saved. `run-now` accepts an `idempotency_token` and a task subset (`only`). A backfill starts many runs with different parameter values. | GA | SDK jobs `RunNow`, `SubmitRun`; docs: jobs/backfill-jobs |
| D1-74 | Git source and run-as identity | A job runs code from a commit as a service identity. | `git_source` gives a repository and a branch, tag or commit. All tasks of a run use the same snapshot. `run_as` is a user, a service principal or a group. | GA | SDK jobs `GitSource`, `JobRunAs`; docs: jobs/git |
| D1-75 | AI and special task types | The user runs AI functions on a table or a volume, GPU training code, or a clean room notebook. | `ai_function_task` (classify, extract, parse document), `ai_runtime_task`, `gen_ai_compute_task`, `clean_rooms_notebook_task`. The docs also name "Lakeflow Integrations" tasks. | beta | SDK jobs; docs: jobs/configure-task |

### 3.4 Declarative pipelines (Lakeflow pipelines)

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D1-76 | Declarative pipeline engine | The user declares datasets and queries. The engine finds the order and runs them. | An update starts compute, evaluates the source files, builds the dataflow graph, validates it and refreshes the datasets. The base is open source Spark Declarative Pipelines. Update options: `validate_only`, `test_only`, development mode. | GA | docs: ldp/concepts/spark-declarative-pipelines; ldp/updates; SDK pipelines `StartUpdate`; CONNECT `pipelines.proto` |
| D1-77 | Streaming tables | The user gets a table that processes each input row one time. | A Delta table with stream checkpoints. One pipeline owns it. Many flows can write to it. | GA | docs: ldp/concepts/streaming-tables |
| D1-78 | Materialized views | The user gets a stored query result that a refresh keeps correct. | A Delta table that one pipeline owns. Each refresh gives the same result as the batch query. | GA | docs: ldp/concepts/materialized-views |
| D1-79 | Incremental refresh of materialized views | A refresh processes only the changed data. | A cost model selects a technique for each update: `ROW_BASED`, `PARTITION_OVERWRITE`, `WINDOW_FUNCTION`, `APPEND_ONLY`, `GROUP_AGGREGATE`, `GENERIC_AGGREGATE`, or `FULL_RECOMPUTE`. It needs serverless pipelines. Row tracking on the sources helps. `REFRESH POLICY` can force or forbid a full refresh. | GA (serverless only) | docs: ldp/incremental-refresh |
| D1-80 | Flows | The user writes more than one query into one target. | A flow is a query plus a target. Types: append (stream), append `ONCE` (batch, one time), AUTO CDC, AUTO CDC from snapshot, update (to a sink), and the default batch flow of a materialized view. | GA (update flow: preview) | docs: ldp/concepts/flows |
| D1-81 | AUTO CDC (SCD type 1 and type 2) | The user applies a change feed to a target table. | The user gives keys, a sequence column, delete and truncate conditions and the SCD type. The engine merges each micro-batch. It orders changes by the sequence value, not by arrival. SCD type 2 adds `__START_AT` and `__END_AT`. | GA (needs serverless or the Pro or Advanced edition) | docs: ldp/cdc |
| D1-82 | AUTO CDC FROM SNAPSHOT | The user gives full snapshots. The engine finds the changes. | The engine compares each snapshot with the last one. A key that is absent is a delete. Snapshots come from a table, files or JDBC. | GA | docs: ldp/cdc |
| D1-83 | Expectations | The user declares data quality rules on a dataset. | A named SQL boolean constraint for each record. Actions: warn (keep the row), drop (remove the row), fail (stop the update). Pass and fail counts go to the event log. | GA | docs: ldp/expectations |
| D1-84 | Sinks | A flow writes to a target outside the pipeline tables. | Delta table, Kafka, Azure Event Hubs, Python custom data source, `foreach_batch_sink`, `foreach_sink`. Python only. Streaming only. | GA | docs: ldp/concepts/sinks |
| D1-85 | Triggered and continuous modes | The user selects batch-like or always-on processing. | Triggered: each flow uses the `AvailableNow` trigger and then stops. Continuous: each flow uses a processing-time trigger with `pipelines.trigger.interval`. Real-time mode is a flow setting. | GA | docs: ldp/concepts/pipeline-mode |
| D1-86 | Refresh types | The user selects what an update does to each dataset. | Refresh (default), full refresh (clear data and checkpoints), reset checkpoints (keep data), and selections of tables or flows. | GA | docs: ldp/concepts/refresh; SDK pipelines `StartUpdate` |
| D1-87 | REPLACE WHERE flows | Each update computes again only the rows that match a predicate. | `FLOW REPLACE WHERE <predicate>`. The engine deletes the matching rows and writes the new result. An update can override the predicate for a backfill. | beta (the marker is on docs: delta/selective-overwrite) | docs: ldp/flows-replace-where |
| D1-88 | Event log and event hooks | The user queries all pipeline events. | One Delta table for each pipeline. Records have `event_type`, `level`, `details` (JSON). Types include `flow_progress`, `update_progress`, `flow_definition`, `planning_information`. A Python hook can receive each event. | GA (hooks: preview) | docs: ldp/monitor-event-log-schema; ldp/event-hooks |
| D1-89 | Python and SQL interfaces | The user writes pipeline code. | Python module `pyspark.pipelines`: `@dp.table`, `@dp.materialized_view`, `@dp.temporary_view`, `@dp.append_flow`, `dp.create_auto_cdc_flow`, `dp.create_sink`, `dp.expect*`. SQL: `CREATE STREAMING TABLE`, `CREATE MATERIALIZED VIEW`, `CREATE FLOW`, `AUTO CDC INTO`. | GA | docs: ldp/developer/python-ref; ldp/developer/sql-ref |
| D1-90 | Standalone materialized views and streaming tables | The user creates one dataset with plain SQL. | Databricks makes a hidden pipeline for the dataset. `SCHEDULE` or `TRIGGER ON UPDATE` starts the refresh. | GA | docs: ldp/concepts/standalone-pipelines |
| D1-91 | Pipeline compute and autoscaling | The pipeline sizes its own compute. | Classic: enhanced autoscaling from task slot use and queue size. Serverless: horizontal and vertical autoscaling, and concurrent micro-batches. | GA | docs: ldp/auto-scaling; ldp/concepts/serverless-vs-classic-compute |
| D1-92 | Rewind and replay | The user returns tables, offsets and checkpoints to an earlier point. | The pipeline makes a rewind point about each hour and keeps it for 7 days. | beta | docs: ldp/rewind |
| D1-93 | Lakeflow Designer | An analyst builds a transformation on a visual canvas. | A "visual data prep" file is a notebook (`<name>.designer.ipynb`) with generated code. Operators: source, join, filter, aggregate, output and user-defined operators. Each operator has a preview on sample rows. | GA (no marker) | docs: designer/what-is-lakeflow-designer; designer/built-in-operators |

### 3.5 Structured Streaming

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D1-94 | Micro-batch engine and triggers | The user runs a DataFrame query on an unbounded input. | Triggers: default (next batch immediately), `processingTime`, `availableNow`, `realTime`. Serverless notebooks and jobs support only `availableNow`. | GA | docs: structured-streaming/triggers |
| D1-95 | Checkpoints and exactly-once | A query continues after a failure with no loss and no duplicate. | The checkpoint path holds the offsets log, the commits log and the state. A batch that failed runs again with the same offsets. The sink must be idempotent. | GA | docs: structured-streaming/checkpoints; PROTOCOL "Transaction Identifiers" |
| D1-96 | Watermarks and output modes | The user limits state and selects when rows go out. | `withWatermark(column, delay)`. Output modes: append, update, complete. Stream-stream joins support only append. | GA | docs: structured-streaming/watermarks; structured-streaming/output-mode |
| D1-97 | Stateful operators and state store | The user aggregates, removes duplicates and joins streams. | State is in a store for each partition and operator. RocksDB is the default provider from DBR 17.3. Changelog checkpoints write only the changed records. | GA | docs: structured-streaming/stateful-streaming; structured-streaming/rocksdb-state-store |
| D1-98 | transformWithState | The user writes custom stateful logic. | A `StatefulProcessor` with value, list and map state, time-to-live and timers. The state schema can change (Avro encoding). | GA (DBR 16.2+) | docs: stateful-applications/index; stateful-applications/schema-evolution |
| D1-99 | Real-time mode | The user gets latency of a few milliseconds. | One long batch (5 minutes by default) processes records as they arrive. All stages are scheduled at the same time. Update mode only. Kafka and Kinesis sources. | GA (not on serverless notebooks or jobs) | docs: structured-streaming/real-time/concepts; structured-streaming/real-time/reference |
| D1-100 | Stream sources and sinks | The user connects to message systems. | Kafka (source and sink), Kinesis, Google Pub/Sub, Pulsar (preview), Event Hubs through the Kafka API, files, Delta tables, a Lakebase or PostgreSQL sink. | GA | docs: connect/streaming/kafka/index; connect/streaming/kinesis/index; connect/streaming/pub-sub |
| D1-101 | Delta streaming source and sink; foreachBatch | A table is the input or the output of a stream. | Source: the reader follows new commits. Sink: the commit holds a `txn` action with the query id and the batch id. `foreachBatch` gives a batch DataFrame to user code (at-least-once). | GA | docs: structured-streaming/delta-lake; structured-streaming/foreach |

### 3.6 Ingestion (Lakeflow Connect)

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D1-102 | Auto Loader | The user loads new files from object storage incrementally. | Streaming source `cloudFiles`. It keeps the set of processed files in RocksDB in the checkpoint. Discovery by directory listing or by file notifications. Schema inference, schema evolution modes and a rescued data column. | GA | docs: ingestion/cloud-object-storage/auto-loader/index; .../schema; .../file-detection-modes |
| D1-103 | File events service | File discovery does not list directories. | One managed queue for each external location receives cloud storage notifications. A cache serves Auto Loader and job triggers. | GA (DBR 14.3+) | docs: ingestion/cloud-object-storage/auto-loader/file-events-explained |
| D1-104 | COPY INTO | The user loads files with one SQL statement that is safe to run again. | The table remembers the loaded files. A new run skips them. | GA | docs: ingestion/cloud-object-storage/copy-into/index |
| D1-105 | SaaS managed connectors | The user copies application data into streaming tables with no code. | A connection in Unity Catalog holds credentials. A serverless ingestion pipeline calls the source API incrementally and writes streaming tables. 72 connectors are listed. | GA for a few (no marker: Salesforce, ServiceNow, Workday Reports, Google Analytics, NetSuite, Confluence, Dynamics 365); beta for most | docs: ingestion/lakeflow-connect/saas-overview |
| D1-106 | Database CDC connectors and ingestion gateway | The user replicates MySQL, PostgreSQL, SQL Server and Oracle tables. | A gateway pipeline on classic compute reads snapshots and change logs continuously. It stages them in a volume. A serverless pipeline applies them with SCD type 1 or 2. | GA (SQL Server, no marker); preview (MySQL, PostgreSQL); beta (Oracle) | docs: ingestion/lakeflow-connect/cdc-overview; SDK pipelines `IngestionGatewayPipelineDefinition` |
| D1-107 | Query-based connectors | The user copies database tables without change data capture. | The pipeline queries the source with a cursor column. It uses a connection or a federated foreign catalog. | GA (no marker) | docs: ingestion/lakeflow-connect/query-based-overview |
| D1-108 | File and streaming managed connectors; SFTP | The user ingests from SharePoint, Google Drive, OneDrive, SFTP, Kafka and RabbitMQ. | The same pipeline model. SFTP extends Auto Loader with a Unity Catalog connection. | beta (Kafka, RabbitMQ, OneDrive); GA (others, no marker) | docs: ingestion/lakeflow-connect/file-connectors-overview; .../streaming-overview; ingestion/sftp |
| D1-109 | Zerobus Ingest | An application pushes records directly into a Delta table. | A serverless endpoint. Interfaces: gRPC SDKs, REST, OTLP, Kafka-compatible API, MQTT. The service validates each record against the table schema, makes it durable and sends an acknowledgment. Order is kept for each stream only. | GA (gRPC, REST, OTLP); preview (Kafka API); beta (MQTT) | docs: ingestion/zerobus-overview; ingestion/zerobus-quotas; ingestion/zerobus-release-stages |
| D1-110 | Custom and community connectors; PySpark data sources | The user writes a connector. | A Python `DataSource` class with batch and stream readers and writers. The user registers it with `spark.dataSource.register`. | GA (DBR 15.4+) | docs: pyspark/datasources; ingestion/custom-connectors |

### 3.7 Federation, external access and sharing

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D1-111 | Query federation and `remote_query` | The user queries an external database with no copy. | A connection plus a foreign catalog. The engine sends filters and other operators to the source over JDBC. Read-only. Sources: MySQL, PostgreSQL, Teradata, Oracle, Redshift, Salesforce Data 360, Snowflake, SQL Server, Azure Synapse, BigQuery, Databricks. `remote_query` sends SQL in the dialect of the source. | GA | docs: query-federation/index; query-federation/remote-queries |
| D1-112 | Catalog federation | The user reads tables of an external catalog directly from object storage. | Unity Catalog crawls the external catalog and makes a foreign catalog. Sources: Hive metastore (legacy, external), AWS Glue, Salesforce Data 360, Snowflake, Palantir Foundry, Workday Data Connect. | GA | docs: query-federation/catalog-federation |
| D1-113 | Unity REST API and credential vending | An external Delta engine reads and writes catalog tables. | The engine gets the table location and a short-lived storage credential from the catalog. Writes to managed Delta tables need catalog commits. | GA (Spark, DuckDB); beta (other clients) | docs: external-access/unity-rest; external-access/credential-vending |
| D1-114 | Iceberg REST catalog | An Iceberg engine reads and writes catalog tables. | Unity Catalog implements the Iceberg REST catalog API. Read and write for managed Iceberg tables. Read-only for Delta tables with Iceberg reads. | GA | docs: external-access/iceberg |
| D1-115 | Compatibility mode | An old client reads a managed table, MV or ST. | Databricks keeps a read-only copy with version 1 Delta and Iceberg metadata at an external location. The default refresh interval is 1 hour. | GA (no marker) | docs: external-access/compatibility-mode |
| D1-116 | OpenSharing (Delta Sharing) provider | The user shares tables and other assets with a different organization. | Securables: share, recipient, provider. A recipient gets a bearer token, an OIDC federation policy or a Databricks sharing identifier. Tables, views, volumes, models, notebooks and functions can be in a share. | GA | docs: opensharing/index; opensharing/create-share |
| D1-117 | Delta Sharing open protocol | A client in any language reads shared tables. | REST API with a bearer token. The server returns table metadata and pre-signed URLs for the data files, or temporary cloud credentials for the table directory. | GA | SHARING "REST APIs", "Access Modes" |

### 3.8 Files

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D1-118 | Volumes, Files API and FILE type | The user governs files that are not tables. | A volume is a Unity Catalog object at `/Volumes/<catalog>/<schema>/<volume>/`. Managed or external. Access through Spark, SQL, a FUSE mount, the CLI and the Files API (multipart upload is beta). A `FILE` column refers to a file from a table row (beta). | GA | docs: volumes/index; volumes/files-api; ingestion/file |
| D1-119 | Workspace files and DBFS | The user keeps code and small data files in the workspace tree. | Workspace files have a 500 MB limit for each file. Git folders sync as workspace files. DBFS root and DBFS mounts are deprecated. | GA (DBFS: deprecated) | docs: files/workspace-basics; dbfs/index; resources/limits |

### 3.9 Languages and APIs

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D1-120 | Spark Connect | A thin client sends query plans to a remote engine. | gRPC service with 12 calls. The client builds an unresolved plan (protobuf). The server analyzes and runs it. Results return as a stream of Arrow batches. | GA | CONNECT `base.proto`; docs: spark/connect-vs-classic |
| D1-121 | PySpark DataFrame API | The user writes transformations in Python. | The reference has 431 class pages and 688 function pages. Groups: DataFrame, Column, reader, writer, grouped data, streaming, catalog, custom data sources, data types. A pandas API on Spark also exists. | GA | docs: pyspark/reference/index |
| D1-122 | SQL, Scala and R | The user selects a language. | SQL and Python are the recommended languages. Scala works with limits on shared compute. R works fully only in notebooks. SparkR is deprecated from DBR 16.0. | GA (SparkR: deprecated) | docs: languages/overview; sparkr/overview |
| D1-123 | Scalar and vectorized UDFs | The user adds a function in Python, Scala or SQL. | Session UDFs or functions that Unity Catalog governs. Vectorized (pandas) UDFs get Arrow batches. Catalog Python UDFs run in an isolated environment with declared dependencies. | GA | docs: udf/index; udf/unity-catalog; udf/pandas; udf/python-batch-udf |
| D1-124 | Table functions and aggregate functions | The user returns many rows for one input, or one value for many rows. | A Python UDTF is a class with an `eval` method that yields rows. An `analyze` method can compute the output schema. UDAFs are session-scoped. | preview (Python UDTF); GA (UDAF) | docs: udf/python-udtf; udf/aggregate-scala |
| D1-125 | Semi-structured data functions | The user queries JSON and nested data. | `parse_json`, `variant_get`, `col:path::type`, `schema_of_variant`, `variant_explode`, `from_json`, higher-order functions on arrays and maps. | GA | docs: semi-structured/variant; semi-structured/index |

### 3.10 Performance and migration

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D1-126 | Disk cache and DataFrame cache | A second read of the same data is faster. | Workers keep local copies of remote Parquet files in a fast format. Eviction is LRU or on a file change. `df.cache()` keeps a result in memory (on serverless it is a session snapshot, preview). | GA | docs: optimizations/disk-cache; compute/serverless/dataframe-cache |
| D1-127 | Adaptive query execution | The engine changes the plan while the query runs. | After each shuffle or broadcast stage, the engine uses the real statistics. It changes join strategies, merges small partitions and splits skewed partitions. | GA | docs: optimizations/aqe |
| D1-128 | Dynamic file pruning and predictive I/O | A join or an update reads fewer files. | The engine collects join key values at run time and skips files of the large table by their statistics. Predictive I/O (Photon) speeds selective scans and uses deletion vectors for updates. | GA | docs: optimizations/dynamic-file-pruning; optimizations/predictive-io |
| D1-129 | Cost-based optimizer and range join | The engine selects the join order and the join method. | `ANALYZE TABLE` collects table and column statistics. The range join optimization puts values into bins. | GA | docs: optimizations/cbo; optimizations/range-join |
| D1-130 | Migration tools | The user moves data and code into the platform. | `CONVERT TO DELTA` (in place), `CLONE` of Parquet tables (incremental), Auto Loader, and "Genie Migrate" to convert SQL and ETL code. The docs have no guide for a move out of the platform. | GA | docs: migration/index; migration/parquet-to-delta-lake |

## 4. User-facing surface

### 4.1 SQL statements (seen in the pages that I read)

- Table DDL: `CREATE TABLE ... [USING iceberg] [CLUSTER BY (...) or CLUSTER BY AUTO] [TBLPROPERTIES (...)]`, `CREATE OR REPLACE TABLE`, `DROP TABLE`, `UNDROP TABLE`.
- `ALTER TABLE`: `ADD COLUMNS`, `ALTER COLUMN`, `REPLACE COLUMNS`, `RENAME COLUMN`, `DROP COLUMN(S)`, `ADD CONSTRAINT`, `DROP CONSTRAINT`, `SET TBLPROPERTIES`, `DROP FEATURE [TRUNCATE HISTORY]`, `CLUSTER BY`, `REPLACE PARTITIONED BY WITH CLUSTER BY`, `SET MANAGED [MOVE or COPY]`.
- DML: `INSERT [WITH SCHEMA EVOLUTION]`, `INSERT ... REPLACE WHERE`, `REPLACE USING`, `REPLACE ON`, `UPDATE`, `DELETE`, `MERGE [WITH SCHEMA EVOLUTION] INTO`, `COPY INTO`.
- Transactions: `BEGIN ATOMIC ... END;`, `BEGIN TRANSACTION;`, `COMMIT;`, `ROLLBACK;`, hint `WITH (allow_nontransactional_read = true)`.
- History: `DESCRIBE HISTORY`, `DESCRIBE DETAIL`, `DESCRIBE TABLE EXTENDED ... AS JSON`, `SELECT ... VERSION AS OF n`, `TIMESTAMP AS OF t`, `table@v123`, `RESTORE TABLE ... TO VERSION AS OF or TIMESTAMP AS OF`.
- Maintenance: `OPTIMIZE [FULL] [WHERE ...] [ZORDER BY ...]`, `VACUUM [FULL or LITE]`, `REORG TABLE ... APPLY (PURGE)`, `REORG TABLE ... APPLY (SHRED VARIANT)`, `ANALYZE TABLE`, `CREATE VECTOR INDEX`.
- Copies: `CREATE TABLE ... DEEP CLONE`, `SHALLOW CLONE`, `CONVERT TO DELTA`.
- Change data: `table_changes()`.
- Pipelines: `CREATE [OR REFRESH] STREAMING TABLE`, `CREATE MATERIALIZED VIEW ... [REFRESH POLICY AUTO or INCREMENTAL or INCREMENTAL STRICT or FULL]`, `CREATE TEMPORARY VIEW`, `CREATE FLOW`, `AUTO CDC INTO ... KEYS ... SEQUENCE BY ... STORED AS SCD TYPE 1 or 2`, `FROM SNAPSHOT (...)`, `FLOW REPLACE WHERE`, `CONSTRAINT name EXPECT (...) ON VIOLATION DROP ROW or FAIL UPDATE`, `EXPLAIN CREATE MATERIALIZED VIEW`.
- Table-valued functions: `read_files`, `read_kafka`, `read_kinesis`, `list_files`, `cloud_files_state`, `remote_query`, `variant_explode`.
- Federation: `CREATE CONNECTION`, foreign catalogs, `REFRESH FOREIGN ...`.

### 4.2 Table properties (seen)

`delta.isolationLevel`, `delta.appendOnly`, `delta.enableChangeDataFeed`, `delta.enableDeletionVectors` (name from the protocol feature; the page example was not printed), `delta.enableRowTracking`, `delta.columnMapping.mode`, `delta.enableTypeWidening`, `delta.enableInCommitTimestamps`, `delta.feature.catalogManaged`, `delta.logRetentionDuration`, `delta.deletedFileRetentionDuration`, `delta.autoOptimize.autoCompact`, `delta.autoOptimize.optimizeWrite`, `delta.universalFormat.enabledFormats`, `delta.parquet.format.version`, `delta.parquet.compression.codec`, `delta.enableVariantShredding`, `delta.liquid.hierarchicalClusteringColumns`, `delta.enableColumnUpdates-preview`, `delta.checkpoint.writeStatsAsJson`, `delta.checkpoint.writeStatsAsStruct`.

### 4.3 REST and RPC APIs

- Jobs API (2.1 and 2.2): `create`, `get`, `list`, `update` (partial), `reset` (replace), `delete`, `run-now`, `runs/submit`, `runs/get`, `runs/list`, `runs/get-output`, `runs/export`, `runs/cancel`, `runs/cancel-all`, `runs/delete`, `runs/repair`, permissions, policy compliance. Source: SDK jobs `api.go`.
- Pipelines API: `Create`, `Get`, `ListPipelines`, `Update`, `Delete`, `Clone`, `StartUpdate`, `Stop`, `GetUpdate`, `ListUpdates`, `ListPipelineEvents`, `ApplyEnvironment`, permissions. Source: SDK pipelines `api.go`.
- Run states: life cycle `QUEUED`, `PENDING`, `RUNNING`, `TERMINATING`, `TERMINATED`, `SKIPPED`, `INTERNAL_ERROR`, `BLOCKED`, `WAITING_FOR_RETRY`. Result `SUCCESS`, `FAILED`, `TIMEDOUT`, `CANCELED`, `MAXIMUM_CONCURRENT_RUNS_REACHED`, `EXCLUDED`, `SUCCESS_WITH_FAILURES`, `UPSTREAM_FAILED`, `UPSTREAM_CANCELED`, `DISABLED`.
- Pipeline update states: `QUEUED`, `CREATED`, `WAITING_FOR_RESOURCES`, `INITIALIZING`, `RESETTING`, `SETTING_UP_TABLES`, `RUNNING`, `STOPPING`, `COMPLETED`, `FAILED`, `CANCELED`.
- Files API for volumes: read, write, list and delete by path; multipart upload (parts 1 to 10000; 5 MiB to 4000 MiB each); range download.
- Unity Catalog: temporary table credentials, the Iceberg REST catalog endpoint, the Unity REST API for Delta clients.
- Delta Sharing: `GET /shares`, `GET /shares/{share}`, `GET /shares/{share}/schemas`, `GET /shares/{share}/schemas/{schema}/tables`, `GET /shares/{share}/all-tables`, `GET .../tables/{table}/version`, `GET .../tables/{table}/metadata`, `POST .../tables/{table}/query`, `GET .../tables/{table}/changes`, `POST .../tables/{table}/queries/{queryId}`, `POST .../tables/{table}/temporary-table-credentials`.
- Spark Connect gRPC service `SparkConnectService`: `ExecutePlan`, `AnalyzePlan`, `Config`, `AddArtifacts`, `ArtifactStatus`, `Interrupt`, `ReattachExecute`, `ReleaseExecute`, `ReleaseSession`, `FetchErrorDetails`, `CloneSession`, `GetStatus`.
- Spark Connect plan nodes (`Relation`): `read`, `project`, `filter`, `join`, `set_op`, `sort`, `limit`, `aggregate`, `sql`, `local_relation`, `sample`, `offset`, `deduplicate`, `range`, `subquery_alias`, `repartition`, `with_columns`, `drop`, `hint`, `unpivot`, `map_partitions`, `group_map`, `co_group_map`, `with_watermark`, `as_of_join`, `lateral_join`, `transpose`, `relation_changes`, `nearest_by_join`, statistics functions and others (about 60 kinds).
- Spark Connect commands: `write_operation`, `write_stream_operation_start`, `streaming_query_command`, `sql_command`, `create_dataframe_view`, `register_function`, `register_table_function`, `register_data_source`, `merge_into_table_command`, `checkpoint_command`, `ml_command`, `pipeline_command` and others.
- Spark Connect pipeline commands: `create_dataflow_graph`, `define_output`, `define_flow`, `drop_dataflow_graph`, `start_run`, `define_sql_graph_elements`, `execute_output_flows`.
- Zerobus Ingest: gRPC streams, REST, a Kafka-compatible API, MQTT, OTLP, Arrow Flight.
- SQL transactions from clients: JDBC driver 3.0.5+, ODBC driver 2.10.0+, the Python SQL connector with `autocommit=False`, the Statement Execution API.

### 4.4 Python entry points

- `pyspark.pipelines` (alias `dp`): `table`, `materialized_view`, `temporary_view`, `append_flow`, `update_flow`, `create_streaming_table`, `create_auto_cdc_flow`, `create_auto_cdc_from_snapshot_flow`, `create_sink`, `foreach_batch_sink`, `foreach_sink`, `expect`, `expect_or_drop`, `expect_or_fail`, `on_event_hook`. The old module name is `dlt`.
- `delta.tables.DeltaTable` for merge, optimize, clone and table creation.
- `spark.readStream.format("cloudFiles")` (Auto Loader); reader options `versionAsOf`, `timestampAsOf`, `readChangeFeed`, `skipChangeCommits`, `maxFilesPerTrigger`, `maxBytesPerTrigger`; writer options `mergeSchema`, `overwriteSchema`, `checkpointLocation`.
- `dbutils.jobs.taskValues.set` and `get`; `dbutils.fs`.
- `spark.dataSource.register`, `spark.udtf.register`, pandas UDF type hints, `StatefulProcessor` with `transformWithState`.

### 4.5 CLI and deployment files

- `databricks fs cp` for volumes (seen). The CLI has command groups for jobs and pipelines. I did not read the CLI definitions.
- Declarative Automation Bundles: YAML files that declare jobs and pipelines. A different research area covers them.

### 4.6 UI pages

- "Jobs & Pipelines" list; job page with the task graph, the "Job details" pane, "Schedules & Triggers", run history and a run details page with resolved parameters.
- Lakeflow Pipelines Editor; pipeline monitoring page with a "Tables" panel and an "Incrementalization" column; event log view.
- Catalog Explorer: table "History" tab with automatic and manual operations.
- "Data ingestion" UI for connections and managed connectors; file upload to create a table.
- Lakeflow Designer canvas.
- Compute UI, Spark UI, query profile.

### 4.7 Product names in late 2026

| Current name | Former names |
| --- | --- |
| OpenSharing | Delta Sharing |
| Lakeflow Jobs | Databricks Workflows, Databricks Jobs |
| Lakeflow pipeline | Delta Live Tables, DLT, Lakeflow Declarative Pipelines |
| AUTO CDC | APPLY CHANGES |
| Declarative Automation Bundles | Databricks Asset Bundles |
| Standard access mode / Dedicated access mode | Shared / Single user |
| Disk cache | Delta cache |
| Genie Code | Databricks Assistant |

Source: docs: resources/product-name-changes.

## 5. Semantics that a re-implementation must get right

### 5.1 Commit protocol of a table

1. Version numbers are contiguous integers. "Delta files are the unit of atomicity for a table, and are named using the next available version number, zero-padded to 20 digits." (PROTOCOL)
2. "Writers MUST never overwrite an existing log entry. When ever possible they should use atomic primitives of the underlying filesystem to ensure concurrent writers do not overwrite each other's entries." (PROTOCOL)
3. "A single log entry MUST NOT include more than one action that reconciles with each other": add and remove with the same `(path, DV)`, more than one `metaData`, more than one `protocol`, more than one `txn` with the same `appId`. (PROTOCOL)
4. Reconciliation: "The latest `protocol` action seen wins"; "The latest `metaData` action seen wins"; "For `txn` actions, the latest `version` seen for a given `appId` wins"; "Logical files in a table are identified by their `(path, deletionVector.uniqueId)` primary key." Scan all file actions and keep only the newest reference for each logical file. (PROTOCOL)
5. Unknown data: "Clients must ignore such unrecognized fields, and should not produce an error when reading a table that contains unrecognized fields." But: "to read a table, readers must implement and respect all features listed in `readerFeatures`". A writer must also respect all reader features. (PROTOCOL)
6. Checkpoints: "Checkpoints for a given version must only be created after the associated delta file has been successfully written." A reader must ignore a multi-part checkpoint that has a missing part. A reader must not assume that a checkpoint exists, with one exception: the cleanup of old log entries must keep a checkpoint for the oldest version that stays. (PROTOCOL)
7. Log cleanup keeps the cutoff checkpoint, its JSON commit and all later commits. The JSON commit stays because checkpoints do not keep `commitInfo`. (PROTOCOL "Metadata Cleanup")
8. `dataChange = false` marks an action that only moves data (compaction). Stream readers skip these actions. `RESTORE` writes `dataChange = true`, thus stream readers see the restored files as new data. (PROTOCOL; docs: tables/history)
9. Idempotent writers: record the progress in a `txn` action in the same commit as the data. The Delta sink of Structured Streaming does this: (1) write the batch id to a write-ahead log, (2) read the `txn` version for `appId = streamId` and skip the batch if the version is equal or larger, (3) write the data, (4) commit the data and the new `txn` together. (PROTOCOL "Transaction Identifiers")
10. In-commit timestamp: the larger of "The time ... at which the writer attempted the commit" and "One millisecond later than the previous commit's `inCommitTimestamp`". `commitInfo` must be the first action. (PROTOCOL)
11. Catalog-managed tables: "A catalog must not ratify version `v` until it has ratified version `v - 1`, and it must ratify version `v` at most once." "Commits must be published _in order_." File system access without the catalog is not supported. (PROTOCOL)
12. "Two overlapping transactions conflict if they both contain a domain metadata action for the same metadata domain." (PROTOCOL)

### 5.2 Isolation and conflict rules

- "Read operations always use snapshot isolation." The default write level is WriteSerializable. (docs: optimizations/isolation/isolation-levels)
- WriteSerializable permits one anomaly: "a `DELETE`, `UPDATE`, or `MERGE` that starts before a concurrent insert can still commit after it. The rows from the insert aren't affected, even if they match the operation's condition." Serializable makes the later operation fail.
- An append commits without a read of the table when (1) it is an `INSERT` or append-mode write and (2) it has "no subqueries or conditionals that reference the table targeted by the write operation".
- "For all cases marked "can conflict" in the conflict matrices, a conflict occurs only if the two operations affect the same set of files." "When a pair can conflict, only the operation that reads the affected data fails."
- A metadata change (for example `ALTER TABLE`) can fail all concurrent writes, also `INSERT`. "Tables with identity columns don't support concurrent transactions."

Conflict matrix without row-level concurrency (docs: optimizations/isolation/row-level-concurrency):

| Pair | WriteSerializable | Serializable |
| --- | --- | --- |
| INSERT + INSERT | Cannot conflict | Cannot conflict |
| INSERT + UPDATE, DELETE, MERGE | Cannot conflict | Can conflict. The UPDATE, DELETE or MERGE fails. |
| INSERT + OPTIMIZE | Cannot conflict | Cannot conflict |
| UPDATE, DELETE, MERGE + the same | Can conflict | Can conflict |
| UPDATE, DELETE, MERGE + OPTIMIZE | Cannot conflict with deletion vectors, unless `ZORDER BY` is used. Can conflict if not. | The same |
| OPTIMIZE + OPTIMIZE | Cannot conflict with deletion vectors, unless `ZORDER BY` is used. Can conflict if not. | The same |

With row-level concurrency, "can conflict" becomes "can conflict when modifying the same row", and `OPTIMIZE` conflicts only with `ZORDER BY`.

### 5.3 Multi-table transactions

- "When you access a table in a transaction, Databricks captures a consistent snapshot of that table at first access." The snapshot is for each table, not one global timestamp.
- "When you commit, Databricks checks each table written by the transaction to determine whether other transactions modified the same data after your transaction began. If conflicts exist, your transaction fails."
- "Each successful transaction appears as a single entry in the table's Delta log, regardless of how many individual statements ran within the transaction."
- Non-interactive transactions use row-level conflict detection. Interactive transactions use table-level detection, but an `INSERT` that does not read the target is an exception.
- Limits: 100 tables read and written, 100 views, 100 intermediate commits for each table, 48 hours total, 10 minutes idle for interactive mode. No DDL. No time travel.
- Source: docs: transactions/index.

### 5.4 Retention and time travel

- Defaults: `logRetentionDuration` 30 days; `deletedFileRetentionDuration` 7 days. "In Databricks Runtime 18.0 and above, time travel queries are blocked if they request a version older than the `deletedFileRetentionDuration` table property".
- "Log files are deleted automatically and asynchronously after checkpoint operations and are not governed by `VACUUM`."
- VACUUM also deletes files that no commit refers to (failed writes). A stream that reads a table must run one time or more in the retention window.
- "Bin-packing optimization is *idempotent*". "Z-ordering is *not idempotent*".

### 5.5 Schema and columns

- "Schema updates conflict with all concurrent write operations." "Updating a table schema terminates any streams reading from that table."
- Schema evolution adds new columns at the end of the schema or at the end of the struct. It keeps the case of the name.
- MERGE: "Only a single row from the source table can match a given row in the target table." `WHEN MATCHED` clauses are evaluated in order; all but the last must have a condition.
- A supplied value for a generated column must be equal (null-safe) to the expression result.
- Identity values "are unique and increment in the direction of the specified step, and in multiples of the specified step size, but are not guaranteed to be contiguous."
- `CHECK` and generation expressions must be deterministic. No UDF, aggregate, window or multi-row functions.

### 5.6 Jobs

- Default `max_concurrent_runs` is 1. "A run is queued when one of the following limits is reached: The maximum concurrent active runs in the workspace. The maximum concurrent `Run Job` task runs in the workspace. The maximum concurrent runs of the job." A queued run waits for 48 hours at most. Without a queue: "Databricks skips runs from most trigger types."
- Run-if: "All succeeded: All dependencies have run and succeeded. This is the default setting. The task is marked as `Upstream failed` if the condition is unmet." "None failed: None of the dependencies failed, and at least one dependency was run."
- Condition task: "`EQUAL_TO`, `NOT_EQUAL` operators perform string comparison of their operands. This means that `“12.0” == “12”` will evaluate to `false`." The four order operators compare numbers.
- "Contents of the double curly braces are not evaluated as expressions, except for date arithmetic."
- A SQL condition "runs *after* other trigger types conditions are evaluated".
- File arrival: "Only new files trigger runs. Overwriting an existing file with a file of the same name does not trigger a run". The check is "best effort ... every minute".
- Trigger timers: the minimum time between triggers is a cooldown after a run. The wait after the last change is a debounce. Each new event starts the debounce timer again. The minimum value is 60 seconds.
- Job completion trigger: all monitored jobs must each give a new completion. "if A completes twice and then B completes, a trigger monitoring A and B starts one downstream run using A's second completion and B's completion."
- Continuous: "There can be only one running instance of a continuous job." "continuous jobs automatically retry the entire job on failure using an exponential backoff algorithm."
- Repair: "The run must not be in progress." A repair runs the selected tasks and, on request, their dependent tasks.
- Git: "All tasks in a job must reference the same commit in the remote repository. When a job run begins, Databricks takes a snapshot of the specified branch or commit".
- Task value: JSON of 48 KiB at most. A For each iteration list is 48 KB at most.

### 5.7 Declarative pipelines

- Ownership: "Streaming tables are owned and updated by a single pipeline." "Pipeline datasets can be defined only once. Because of this, they can be the target of only a single operation across all pipelines. The exception is streaming tables with append flow processing".
- Streaming table: "Each input row is handled only once". A query change applies only to new rows. "Joins in streaming tables do not recompute when dimensions change."
- Materialized view: "Materialized views guarantee equivalent results to batch queries." An incremental refresh must give the same result as a full refresh.
- Source code: "A pipeline evaluates its source code multiple times during planning and runs." A dataset function must only return a DataFrame.
- Expectations:

| Action | SQL | Result |
| --- | --- | --- |
| warn (default) | `EXPECT` | "Invalid records are written to the target." |
| drop | `EXPECT ... ON VIOLATION DROP ROW` | "Invalid records are dropped before data is written to the target." The count goes to the metrics. |
| fail | `EXPECT ... ON VIOLATION FAIL UPDATE` | "Invalid records prevent the update from succeeding." The transaction rolls back. |

- AUTO CDC: the sequence column gives the order. A late event with a lower sequence value does not replace a newer value ("The earlier `UPDATE` at `sequenceNum=5` was dropped because a later update at `sequenceNum=6` arrived."). `NULL` sequence values are not supported. SCD type 2 rows hold the sequence values in `__START_AT` and `__END_AT`; the current row has `__END_AT = null`.
- Snapshot CDC: a key that is absent from a newer snapshot is a delete at the snapshot version. "The snapshot version and the CDC sequencing column form one ordering domain."
- Refresh:

| Update type | Materialized view | Streaming table |
| --- | --- | --- |
| Refresh | New result of the query; incremental when it costs less | Only new records, with the current definition |
| Full refresh | Full computation | "Clears data from streaming tables, clears checkpoints from flows, and reprocesses all records from the data source." |
| Reset checkpoints | Not applicable | Clears checkpoints, keeps data, processes all records again |

- Triggered mode uses the `AvailableNow` trigger. In continuous mode the pipeline does an update "only when the contents of those dependent tables have changed".
- Floating-point `SUM` and `AVG` force a full refresh of a materialized view. Non-deterministic functions are permitted only as time functions in `WHERE`.

### 5.8 Streaming and ingestion

- "Each query must have a different checkpoint location."
- A restart with the same checkpoint permits changes to filters, rate limits and trigger intervals. It does not permit changes to the number, type or order of sources, to stateful operators, to the state schema or to the sink type. "The number of shuffle partitions is fixed at the time the checkpoint is created."
- Watermark: "Queries always process records that arrive within the threshold. Queries might still process records that arrive outside the threshold, but this isn't guaranteed." With many inputs the global watermark is the minimum by default.
- Append mode emits a row only when it cannot change. Delta sinks accept append and complete modes only.
- "Structured Streaming guarantees exactly-once processing but doesn't deduplicate records from data sources." "`foreachBatch()` provides only at-least-once write guarantees."
- Auto Loader: "their metadata is persisted in a scalable key-value store (RocksDB) in the *checkpoint location*". "Auto Loader does not guarantee the order in which files are discovered or processed".
- Auto Loader schema: it "samples the first 50 GB or 1000 files that it discovers, whichever limit is crossed first". JSON, CSV and XML columns are strings by default. On a new column "the stream stops with an `UnknownFieldException`" after the schema is updated; a restart continues.
- "`COPY INTO` is retriable and idempotent — files in the source location that have already been loaded are skipped on subsequent runs."
- Zerobus: "Ordering is guaranteed per stream." Delivery is at-least-once with acknowledgments and client retries.

### 5.9 Protocols for external engines

- Delta Sharing: "if `accessModes` is not present, the client should assume the server only supports URL-based access." The query response is newline-delimited JSON: protocol, metadata, then files.
- Spark Connect: transformations are lazy and their analysis is also lazy. Schema access starts an RPC. Temporary views resolve by name at execution. UDFs are serialized at execution. (docs: spark/connect-vs-classic)
- Credential vending gives a short-lived token and a storage location for one table. The principal needs `EXTERNAL USE SCHEMA`. External clients cannot run `OPTIMIZE`, `VACUUM` or `ANALYZE` on managed tables.

## 6. Pain points

### 6.1 Top open issues by reactions (queried 2026-11-24)

- Subqueries in DELETE and UPDATE predicates: https://github.com/delta-io/delta/issues/730 (+22), https://github.com/delta-io/delta/issues/826 (+20).
- No bucketed tables: https://github.com/delta-io/delta/issues/524 (+24).
- Hidden partitioning by timestamp: https://github.com/delta-io/delta/issues/490 (+22).
- Catalog compatibility between systems: https://github.com/delta-io/delta/issues/1045 (+18); three-level names in open source Spark: https://github.com/delta-io/delta/issues/2434 (+17).
- MERGE performance and file sizes: https://github.com/delta-io/delta/issues/517 (+17), https://github.com/delta-io/delta/issues/500 (+13).
- Features that are in Databricks but not in the open source engine: Bloom filters https://github.com/delta-io/delta/issues/1347, clones https://github.com/delta-io/delta/issues/1387, automatic statistics https://github.com/delta-io/delta/issues/581, WriteSerializable https://github.com/delta-io/delta/issues/1261.
- Log replay cost on object stores: https://github.com/delta-io/delta/issues/1568. VACUUM dry run output: https://github.com/delta-io/delta/issues/454.
- Non-JVM implementation (delta-rs) cannot keep up with the feature list: liquid clustering https://github.com/delta-io/delta-rs/issues/2043 (+12), feature support list https://github.com/delta-io/delta-rs/issues/3249, catalog-managed commits https://github.com/delta-io/delta-rs/issues/4549, deletion vectors on write https://github.com/delta-io/delta-rs/issues/4512, compaction against concurrent appends https://github.com/delta-io/delta-rs/issues/2700.
- Sharing clients: credential handling and write support: https://github.com/delta-io/delta-sharing/issues/269, https://github.com/delta-io/delta-sharing/issues/33.
- Deployment tools: variable substitution in bundles https://github.com/databricks/cli/issues/1915 (+23), target-specific includes https://github.com/databricks/cli/issues/2878 (+15), table triggers on tables that do not exist yet https://github.com/databricks/cli/issues/4437 (+11).

### 6.2 Documented limits that users hit

- Jobs: 2,000 tasks at the same time and 750 parent tasks for each workspace; 10,000 jobs created each hour; 12,000 saved jobs; 12,000 active triggers; API rate limits of 10 to 20 requests each second. (docs: resources/limits; jobs/triggers)
- Pipelines: 1,000 concurrent updates; 1,000 tables for each pipeline; no `pivot()`; a dataset has one owner pipeline. (docs: ldp/limitations)
- Identity columns stop concurrent writes. Informational constraints are not enforced. (docs: tables/features/generated-columns; tables/constraints)
- Protocol upgrades are hard to reverse: "Most protocol version upgrades are irreversible and might break existing Delta Lake table readers, writers, or both." (docs: tables/features/feature-compatibility)
- Each new table feature needs a higher runtime for all readers. Example: type widening tables "can only be read by Databricks Runtime 15.4 LTS and above".
- A schema change stops all streams that read the table. A stream needs a `schemaTrackingLocation` for renames and drops.
- Incremental refresh of materialized views works only on serverless pipelines. On classic compute a materialized view is always computed in full. (docs: ldp/concepts/refresh)
- Serverless compute: no R, no RDD API, only `AvailableNow` triggers in notebooks and jobs, no custom data source JARs. (docs: compute/serverless/limitations)
- The CDC ingestion gateway runs continuously on classic compute and has a continuous cost. (docs: ingestion/lakeflow-connect/cdc-overview)
- S3: no bucket versioning; all writers must use the same atomic commit method. (docs: delta/s3-limitations)
- File arrival trigger without file events: 10,000 files in the path and 50 jobs at most. (docs: jobs/file-arrival-triggers)

### 6.3 Operational burden

- Many features have a matrix of runtime version, access mode and compute type. The docs repeat these matrices on most pages.
- Three table kinds (managed, external, foreign) and two formats (Delta, Iceberg) have different feature sets.
- Product names change often (section 4.7). Old names stay in APIs and error codes.
- The user must write the retry logic for write conflicts.
- Stateful streams fix the shuffle partition count and the state schema at checkpoint creation.
- The docs have no guide for a move out of the platform. The exit path is the open formats and the open catalog APIs.

## 7. For a from-scratch competitor

### MUST

- D1-01, D1-02, D1-03, D1-11: the log, the snapshot rules, checkpoints and table features. All other table functions depend on them. Compatibility with open Delta readers gives trust.
- D1-04, D1-05: concurrent writers with conflict detection. A table format without this is not safe for jobs and pipelines.
- D1-09: history, time travel and restore. They come almost free from the log, and users expect them.
- D1-13, D1-14, D1-17: schema enforcement, schema evolution and enforced constraints. They are the base data quality functions.
- D1-25, D1-26, D1-27: compaction, vacuum and file statistics. Without them tables become slow and large.
- D1-29: MERGE. It is the standard upsert statement in each ETL job.
- D1-35, D1-36: managed and external tables in a catalog.
- D1-44, D1-48: a cluster runtime on the servers of the user, with a native columnar engine. For this team the engine is the product, not an option.
- D1-55, D1-56, D1-61, D1-62, D1-67, D1-69, D1-70, D1-71, D1-72: a job DAG with code tasks, dependencies, cron schedules, parameters, retries, repair, notifications and a run queue.
- D1-76, D1-77, D1-78, D1-83, D1-86, D1-89: declarative pipelines with streaming tables, materialized views, expectations and refresh types, in SQL and Python.
- D1-94, D1-95, D1-101: an incremental engine with checkpoints and an exactly-once table sink. Streaming tables and file ingestion need it.
- D1-102, D1-104: incremental file ingestion with schema inference, and an idempotent load statement.
- D1-118: governed file storage (volumes) for data that is not a table.
- D1-121, D1-122, D1-123: a Python DataFrame API, SQL and Python UDFs. The brief says that Python must work.

### SHOULD

- D1-07, D1-08, D1-10: commits through the catalog and multi-table transactions. A self-hosted system with its own catalog can do this from the start, and it removes the dependency on "create if absent" storage.
- D1-20, D1-06, D1-22, D1-21: deletion vectors, row-level concurrency, row tracking and change data feed. Incremental refresh and low-conflict writes depend on them.
- D1-23: liquid clustering. It is the recommended layout and replaces partition design.
- D1-15, D1-16, D1-18, D1-19, D1-30, D1-37: rename and drop columns, type widening, generated and identity columns, selective overwrite, clones. Users of the reference product use them daily.
- D1-28: automatic maintenance. A simple scheduler for compaction and vacuum is sufficient at first.
- D1-31, D1-125: VARIANT and JSON functions for semi-structured data.
- D1-59, D1-60, D1-63, D1-64, D1-65, D1-68, D1-58, D1-73, D1-74: branches, loops, file and table triggers, continuous jobs, task values, pipeline and run-job tasks, one-time runs, Git source.
- D1-79, D1-80, D1-81, D1-82, D1-84, D1-85, D1-88: incremental refresh of materialized views, flows, AUTO CDC, sinks, continuous mode and the event log. These are the reasons why users select the declarative layer.
- D1-96, D1-97, D1-100: watermarks, stateful operators and a Kafka source and sink.
- D1-106, D1-110, D1-109: database CDC for PostgreSQL and MySQL, a connector API, and a push ingestion API.
- D1-111: query federation to PostgreSQL and other databases over a standard driver.
- D1-114, D1-33, D1-113: Iceberg REST catalog and Iceberg metadata for Delta tables, so that other engines can read the data.
- D1-120: a Spark Connect compatible endpoint. It lets PySpark clients work without a port of the client library.
- D1-126, D1-127, D1-128, D1-129: caches, adaptive execution, run-time file pruning and a cost-based optimizer.
- D1-47, D1-52, D1-53: user isolation on shared compute, Python library management and GPU scheduling.
- D1-130: read and convert Parquet and Delta tables in place. This is the migration path into the product.

### LATER

- D1-12, D1-24, D1-32, D1-38, D1-39, D1-40, D1-41, D1-42, D1-43: feature removal, Z-order, collations, temporary tables, row expiry, column files, Parquet page options, indexes, archive tiers. They are narrow or new.
- D1-34: managed Iceberg tables as a second native format. One native format is sufficient.
- D1-45, D1-46, D1-49, D1-50, D1-51, D1-54: serverless, pools, runtime variants, policies, init scripts, containers. They solve cloud cost and fleet problems that a few owned servers do not have.
- D1-57, D1-66, D1-75: BI, dbt and AI task types, and the beta triggers.
- D1-87, D1-90, D1-91, D1-92, D1-93: replace-where flows, standalone datasets, autoscaling, rewind and the visual designer.
- D1-98, D1-99: custom stateful processors and real-time mode.
- D1-103, D1-105, D1-107, D1-108: the file events service and the long list of SaaS, query-based and file connectors. Select a few sources by user demand.
- D1-112, D1-115, D1-116, D1-117: catalog federation, compatibility copies and data sharing. The open sharing protocol is small and can come when partners ask for it.
- D1-119, D1-124: workspace files, DBFS (deprecated in the reference product), table functions and aggregate functions.

## 8. Not verified

- I read the Delta protocol in part (about 900 of 3163 lines). I did not read the deletion vector file format, the checkpoint schema, the column mapping rules, the row tracking rules or the variant encoding line by line.
- The internal design of control services is not in the docs: the Jobs scheduler, the pipelines planner, the cost model of incremental refresh, the row-level conflict algorithm, the predictive optimization selection logic, Photon internals and the Unity Catalog commit API.
- The release status of each managed connector comes from an automatic scan for "Beta" or "Preview" in the first 40 lines of each main page. A page with no marker is listed as GA. For Salesforce and SQL Server I scanned the concepts and overview pages.
- The docs say that AUTO CDC is not in Apache Spark Declarative Pipelines. But `pipelines.proto` on the Apache Spark master branch has `AutoCdcFlowDetails` with an SCD type. I did not find which Spark release has it.
- "GA" in the inventory means "no preview marker on the page". The page for generated columns shows a Public Preview marker, which is not what I expected. I did not find the reason.
- I did not read these pages in detail: `tables/table-properties`, `tables/history-schema`, `tables/operations/clone-unity-catalog`, `tables/external-partition-discovery`, `tables/foreign`, `transactions/transaction-modes`, `ldp/cdc-advanced`, `ldp/cdc-bitemporal`, `ldp/parameters`, `ldp/unit-testing`, `jobs/large-jobs`, `jobs/trigger-sql-conditions`, `jobs/model-update-triggers`, the per-task pages below `jobs/tasks/`, `compute/custom-containers`, `opensharing/` recipient pages, `lakehouse-architecture/`, and the per-connector pages.
- The names of the two hidden row tracking metadata fields and the statistics table properties were not in my extracts. They are not in this file.
- The row tracking, deletion vector and change data feed rows describe the mechanism from the protocol field names and the docs summaries. I did not confirm how Databricks computes the automatic change data feed.
- The exact list of `REFRESH POLICY` semantics for `INCREMENTAL` and `FULL` was not read. Only `AUTO` and `INCREMENTAL STRICT` have descriptions in my notes.
- Temporary tables, Auto TTL, compatibility mode, query-based connectors and Lakeflow Designer have no preview marker on the pages that I scanned. I list them as GA, but I did not find a release statement for them.
- Pricing, DBU rates and performance numbers are not in this file. The docs give vendor claims only (for example "up to 100x faster" for real-time mode).
- I did not see any text in the fetched pages that gives instructions to an AI agent. I read extracts, not all the text of each page.
