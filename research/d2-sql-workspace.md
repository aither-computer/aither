# D2: Databricks SQL, BI, notebooks, developer tools, apps and Lakebase

Scope: the Databricks documentation for AWS, read on 2026-11-24. Keys for the Source column:

- `DOCS/` = `https://docs.databricks.com/aws/en/` (add `.md` or `/index.md` to get markdown)
- `API/` = `https://docs.databricks.com/api/` (add `.md`; the index is `API/llms.txt`)
- `GH/` = `https://github.com/`

Status rule: REST API pages print a "Launch stage". Doc pages print a banner only for Beta and Preview.
"GA" in this file means "API page says GA" or "the doc page that I read has no banner". See section 8.
Status words: GA, beta, preview, deprecated, unknown.

## 1. Summary

1. This area is the user-facing half of Databricks: SQL warehouses, the SQL dialect, dashboards, alerts, natural-language query, notebooks, developer tools, hosted apps and a managed Postgres.
2. Analysts use the SQL editor, AI/BI dashboards and Genie. Engineers and data scientists use notebooks. Platform teams use the CLI, bundles, SDKs and Terraform.
3. The platform is closed-source SaaS. Public repositories exist only for the CLI, the SDKs, some drivers, the IDE extension, the Terraform provider and the dbt adapter.
4. The surface is very large: 1,250 SQL doc pages, about 825 built-in functions, 96 REST API groups, about 130 CLI command groups, 43 bundle resource types.
5. In late 2026 an AI agent ("Genie Code") is in each tool: notebooks, SQL editor, dashboards, alerts, comments, and a background monitor (ZeroOps, Beta).
6. Many products have new names: Asset Bundles are "Declarative Automation Bundles", Genie spaces are "Genie Agents", Databricks Assistant is "Genie Code", Repos are "Git folders".
7. Recent changes: Lakehouse Real-Time warehouses (Beta), all Lakebase instances on the autoscaling platform (July 2026), bundles without Terraform (CLI 1.20.0), `MATCH_RECOGNIZE` (Beta, June 2026), paid Genie Code (July 2026).
8. Most new features need Unity Catalog, cloud object storage and serverless compute in the vendor account.

## 2. Architecture

The internal services are not public. This section gives only what the docs and API definitions show.

### 2.1 Planes

- Control plane (vendor account): web application, REST API, workspace object store, notebook service, dashboard service, alert scheduler, Git folder service, query history.
- Serverless compute plane (vendor account): serverless SQL warehouses, serverless notebook compute, Apps, Lakebase, managed pipelines for materialized views.
- Classic compute plane (customer cloud account): pro and classic SQL warehouses and all-purpose clusters. "Its compute layer exists in your AWS account rather than in your Databricks account." (`DOCS/compute/sql-warehouse/warehouse-types`)

### 2.2 Components, state and protocols

| Component | State that it owns | How it talks | Source |
| --- | --- | --- | --- |
| Workspace service | Folders, notebooks, files, queries, dashboards, alerts, ACLs, trash. Notebook files are in the control-plane database. | REST `/api/2.0/workspace/*` (import, export, list, mkdirs, delete, get-status). | `DOCS/repos/limits`, `API/workspace-files/v1` |
| Notebook service | Notebook cells, outputs, revision history, comments, widget layout, notebook dashboards. | Browser client with real-time co-edit (protocol not documented). It sends commands to an execution context on the attached compute. | `DOCS/notebooks/` |
| Execution context | One REPL for each language of a notebook (Python through the IPython kernel, Scala, R, SQL). Variables are in the REPL. | Command Execution API 1.2: `contexts/create`, `commands/execute`, `commands/status`, `commands/cancel`. Session restore on serverless uses Spark Connect session migration. | `API/command-execution/v2`, `DOCS/notebooks/notebooks-code` |
| SQL warehouse | Clusters of one size, a query queue (maximum 1,000), a local result cache in memory, a disk cache on local SSD, sessions. | Thrift ("legacy" in the docs) or the Statement Execution REST API. Results go inline or as Arrow files in cloud storage with presigned URLs (Cloud Fetch). | `DOCS/compute/sql-warehouse/warehouse-behavior`, `DOCS/integrations/odbc/capability` |
| Remote result cache | Query results in workspace system storage, 24 hours, shared by all warehouses of a workspace (serverless only). | A cluster reads it after a miss in its local cache. | `DOCS/sql/user/queries/query-caching` |
| Query history | One record for each statement: text, status, user, compute, metrics, profile. | UI, `GET /api/2.0/sql/history/queries`, table `system.query.history`. | `DOCS/sql/user/queries/query-history` |
| Dashboard service ("Lakeview") | Draft and published versions as `.lvdash.json`, schedules, subscriptions, a 24-hour result cache. | Datasets run as SQL on a warehouse. Small results go to the browser, which filters and aggregates there. | `DOCS/dashboards/caching`, `API/lakeview/v1` |
| Alert service | Alert definition (`.dbalert.json`), schedule, evaluation history. | It runs the query on a warehouse on a Quartz cron schedule and sends notifications. | `DOCS/sql/user/alerts/` |
| Genie | Agent ("space") configuration, knowledge store, conversations, benchmarks. | A compound AI system makes SQL from a question and runs it on a warehouse with the user's permissions. | `DOCS/genie-agents/concepts` |
| Git folder service | A server-side clone of a remote repository. Non-notebook files stay on control-plane disk for up to 30 days. | HTTPS to the Git provider with stored credentials, or through a Git proxy. | `DOCS/repos/limits` |
| CLI, SDKs, bundles | Local profile file `.databrickscfg`. Bundle deployment state is at `workspace.state_path` (default `${workspace.root}/state`). | All call the REST API. Bundles use the "direct" engine (Go SDK) since CLI 1.3.0. | `DOCS/dev-tools/bundles/direct` |
| Databricks Connect | None (thin client). | Spark Connect: gRPC with unresolved logical plans and Arrow. | `DOCS/dev-tools/databricks-connect/` |
| Apps runtime | App source, deployments, one service principal for each app. No durable app state. | A proxy does OAuth, forwards the request with `X-Forwarded-*` headers. The app listens on `DATABRICKS_APP_PORT`. | `DOCS/dev-tools/databricks-apps/` |
| Lakebase | Postgres data as WAL in safekeepers and pages in pageservers and S3. | Postgres wire protocol, PgBouncer, a PostgREST-compatible Data API, control API `postgres/v1`. | `DOCS/oltp/projects/architecture` |
| Metric views | A YAML definition in Unity Catalog and optional materialized views. | The query optimizer rewrites `MEASURE()` queries. | `DOCS/uc-semantics/metric-views/` |

### 2.3 External systems that this area needs

- Unity Catalog (catalog, privileges, row filters, column masks). Each feature in this file calls it.
- Cloud object storage (S3): Cloud Fetch result files, remote result cache, notebook session snapshots, Lakebase pages.
- Cloud virtual machines for pro and classic warehouses (`i3` instances with local SSD).
- An OAuth and OIDC identity service: user login, service principals, token federation, app authorization, embed tokens.
- A Git provider: GitHub, GitLab, Bitbucket or Azure DevOps.
- Email, Slack, Microsoft Teams, PagerDuty and webhooks for subscriptions and alert notifications.
- External LLM providers for all Genie features ("Partner-powered AI features" must be on).
- Managed pipelines (Lakeflow) for materialized views, streaming tables, synced tables and metric view materialization.

## 3. Capability inventory

Groups: SQL warehouses 001–026, SQL language 027–041, notebooks 042–065, workspace 066–069, dashboards and BI 070–086, developer tools 087–097, apps 098–101, Lakebase 102–116, small sections 117–125, integrations 126–129.

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D2-001 | SQL warehouse | Creates a named compute resource for SQL. Sets cluster size, minimum and maximum cluster count, auto stop, type, tags and channel. | A warehouse is a set of clusters of one size. Sizes are 2X-Small to 5X-Large (1 to 512 workers; default X-Large). A query to a stopped warehouse starts it. The service replaces each cluster after 24 hours. | GA (5X-Large: preview) | `DOCS/compute/sql-warehouse/create`, `DOCS/compute/sql-warehouse/warehouse-behavior` |
| D2-002 | Warehouse types | Selects serverless, pro or classic. | Photon is in all types. Predictive IO is in pro and serverless. Intelligent Workload Management is only in serverless. Serverless starts in 2 to 6 seconds. Pro and classic start in about 4 minutes in the customer account. | GA | `DOCS/compute/sql-warehouse/warehouse-types` |
| D2-003 | Rule-based scale and queue (pro, classic) | Sets minimum and maximum clusters. The docs recommend one cluster for each 10 concurrent queries. | The service estimates the time to complete all running and queued queries. It adds 1, 2 or 3 clusters by threshold (see section 5). The queue holds a maximum of 1,000 queries. | GA | `DOCS/compute/sql-warehouse/warehouse-behavior` |
| D2-004 | Intelligent Workload Management (serverless) | Sets only a size and a maximum cluster count. | A machine-learning model predicts the resources of each new query. The query starts if capacity exists. If not, it goes to the queue. The autoscaler adds clusters when the wait time increases. The model is not documented. | GA | `DOCS/compute/sql-warehouse/warehouse-behavior` |
| D2-005 | Auto stop | Sets the idle minutes before the warehouse stops. | Default 45 minutes for pro and classic (minimum 10). Default 10 minutes for serverless (minimum 5 in the UI, 1 through the API). A stopped warehouse has no cost. | GA | `DOCS/compute/sql-warehouse/create` |
| D2-006 | Statement timeout | Limits the run time of a statement. | Parameter `STATEMENT_TIMEOUT`, 0 to 172,800 seconds, default 2 days. Scopes: session, then warehouse (API field `statement_timeout`), then workspace. A change at warehouse scope restarts the warehouse. | GA | `DOCS/sql/language-manual/parameters/statement_timeout` |
| D2-007 | Warehouse access control and defaults | Grants CAN VIEW, CAN USE, CAN MONITOR or CAN MANAGE. Sets a workspace default warehouse and a per-user override. | ACL on the warehouse object. CAN VIEW shows the warehouse and its query history but gives no right to run queries. The API has `default-warehouse-override` resources. | GA | `DOCS/compute/sql-warehouse/create`, `API/warehouses/v1` |
| D2-008 | Lakehouse Real-Time warehouse | Serves selective read queries in less than one second to many concurrent clients. | A separate serverless type. "Query size" Small to X-Large sets the compute of one query. Autoscale is in DBUs (maximum 960 DBU per hour). It supports `SELECT` and CTAS only. It accepts only the Statement Execution API (Thrift gives SQLSTATE `KP001`). | beta | `DOCS/compute/sql-warehouse/real-time` |
| D2-009 | Result caches and disk cache | Gets a repeated query result without a new run. Disables it with `SET use_cached_result = false`. | Four layers: UI cache (per user, maximum 7 days), local result cache (memory of one cluster), remote result cache (serverless, 24 hours, shared in the workspace), disk cache (data files on local SSD). A table update invalidates result caches. | GA | `DOCS/sql/user/queries/query-caching` |
| D2-010 | Query history | Lists, filters, examines and cancels statements. | Records have status (QUEUED, RUNNING, FINISHED, FAILED, CANCELED), user, compute, duration parts, I/O metrics. Access: owner, or CAN VIEW on the warehouse. API time range is 30 days maximum. Also in `system.query.history`. | GA | `DOCS/sql/user/queries/query-history`, `API/query-history/v1/list-queries` |
| D2-011 | Query profile and performance insights | Finds the slow operator of a query. Shares a profile as JSON. | A DAG of operators with time, peak memory and row counts. Tabs: details, top operators, query text. Verbose mode shows hidden operators. A cached result has no profile. Insights rank suggestions by projected effect. | GA | `DOCS/sql/user/queries/query-profile` |
| D2-012 | Warehouse monitor page | Sees load and scale events of one warehouse. | Charts: peak query count (5-minute windows, running plus queued), completed query count, running clusters with activity annotations. Time range 8 hours to 14 days. | GA | `DOCS/compute/sql-warehouse/monitor/` |
| D2-013 | Query tags | Tags statements for cost and source analysis. | Key-value pairs, maximum 20 for each statement. Set with `SET QUERY_TAGS` or the API field `query_tags`. They appear in query history. dbt adds `@@dbt_model_name`. | GA | `DOCS/sql/user/queries/query-tags`, `API/statement-execution/v1/execute-statement` |
| D2-014 | Statement Execution API | Runs SQL over HTTP without a driver. | `POST /api/2.0/sql/statements`. Synchronous wait of 5 to 50 seconds or asynchronous poll. Results are inline JSON (25 MiB maximum) or chunked external links in JSON, Arrow stream or CSV (100 GiB maximum). Version 2 has the warehouse ID in the path and works only with Real-Time warehouses. | GA (v2: preview) | `API/statement-execution/v1/execute-statement`, `API/statement-execution/v2/statement-execution` |
| D2-015 | JDBC driver | Connects Java tools and applications. | Open source (Apache 2.0), version 3. It uses Thrift or the Statement Execution API (`UseThriftClient`). Arrow serialization and Cloud Fetch are on by default. It supports OAuth, native parameters and volume file ingestion. The Simba driver is legacy. | GA | `DOCS/integrations/jdbc-oss/` |
| D2-016 | ODBC driver | Connects BI tools and C applications. | Version 2.x. Arrow results from 2.6.15. Cloud Fetch from 2.6.17: the server writes Arrow files of 20 MB maximum to workspace storage and returns presigned URLs. It applies to results larger than 1 MB. An open-source ODBC driver 0.5.0 is in Beta. | GA (OSS driver: beta) | `DOCS/integrations/odbc/capability`, `DOCS/integrations/odbc-oss/` |
| D2-017 | Language connectors and SQL tools | Runs SQL from Python, Go, Node.js, the terminal or an editor. | Python connector follows PEP 249, has optional PyArrow, native parameters and a SQLAlchemy dialect. Also: Go driver, Node.js driver, pyodbc, SQL CLI, SQLTools driver, DataGrip, DBeaver. The newest Python, Node.js and Go drivers have a `kernel` option for Real-Time warehouses. | GA | `DOCS/dev-tools/sql-drivers-tools`, `DOCS/dev-tools/python-sql-connector` |
| D2-018 | SQL warehouse sessions | Runs statements one at a time and keeps state between them. | A session holds variables, temporary views, temporary tables, current catalog and schema, and query tags. The key is (query object, warehouse). It expires after 8 hours without a command. It survives a warehouse restart. | GA | `DOCS/sql/user/queries/sessions` |
| D2-019 | Session variables | Declares typed variables and uses them in later statements. | `DECLARE [OR REPLACE] VARIABLE`, `SET VAR`, `DROP TEMPORARY VARIABLE`. Variables are in schema `system.session`. They resolve last in name resolution. `IDENTIFIER(var)` makes an object name from a variable. | GA | `DOCS/sql/language-manual/sql-ref-variables` |
| D2-020 | Parameter markers | Sends values apart from the SQL text. | Named `:name` or unnamed `?`. One statement cannot mix them. Each value has a type. From runtime 18.0 a marker is legal where a literal is legal. The Statement Execution API accepts only named markers. | GA | `DOCS/sql/language-manual/sql-ref-parameter-marker` |
| D2-021 | SQL scripting | Writes procedural logic in SQL. | SQL/PSM compound statement `BEGIN ... END` with local variables, conditions, EXIT and CONTINUE handlers, cursors, IF, CASE, WHILE, REPEAT, LOOP, FOR, LEAVE, ITERATE, SIGNAL, RESIGNAL, GET DIAGNOSTICS and `EXECUTE IMMEDIATE`. | GA | `DOCS/sql/language-manual/sql-ref-scripting` |
| D2-022 | Stored procedures | Saves a script in the catalog and calls it. | `CREATE PROCEDURE` with IN, OUT and INOUT parameters and `SQL SECURITY INVOKER` or `DEFINER`. `CALL` runs it. It needs the `CREATE FUNCTION` privilege. A procedure name is unique among all routines of a schema. | GA | `DOCS/sql/language-manual/sql-ref-syntax-ddl-create-procedure` |
| D2-023 | Multi-statement transactions | Commits changes to more than one table as one unit. | Interactive form: `BEGIN TRANSACTION`, statements, `COMMIT` or `ROLLBACK`. No nested transactions. Non-interactive form: `BEGIN ATOMIC ... END`. A failed statement rolls back all changes. | GA | `DOCS/transactions/`, `DOCS/sql/language-manual/sql-ref-syntax-txn-begin` |
| D2-024 | Standalone materialized views | Stores a query result as a table and refreshes it. | `CREATE MATERIALIZED VIEW` is synchronous and makes a hidden serverless pipeline. Refresh is manual, by `SCHEDULE`, by `TRIGGER ON UPDATE` or by a job. Refresh is incremental when the query and sources permit; if not, it is a full recompute. | GA | `DOCS/sql/mv-st/materialized`, `DOCS/optimizations/incremental-refresh` |
| D2-025 | Standalone streaming tables | Loads new data incrementally with SQL. | `CREATE OR REFRESH STREAMING TABLE ... AS SELECT ... FROM STREAM ...`. Each table has its own pipeline. Sources include files (`read_files`) and Kafka (`read_kafka`). A refresh appends only new source data. | GA | `DOCS/sql/mv-st/streaming` |
| D2-026 | SQL editor and saved queries | Writes, runs, saves, shares and schedules queries. | Tabs, schema browser, results table, charts, parameter widgets, data profile of results, download. A query is a workspace object with ACLs and the API `/api/2.0/sql/queries`. Git stores it as `.dbquery.ipynb`. | GA (Git storage: preview) | `DOCS/sql/user/sql-editor/`, `DOCS/sql/dbsql-api-latest` |
| D2-027 | DDL statements | Creates and changes catalog objects. | 14 ALTER, 19 CREATE and 17 DROP statements, plus COMMENT ON, DECLARE VARIABLE, REPAIR TABLE, REFRESH, SET TAG, UNSET TAG, SYNC, TRUNCATE TABLE, UNDROP and ANALYZE. `CREATE FUNCTION` accepts SQL, Python, Scala and Java. | GA | `DOCS/sql/language-manual/` |
| D2-028 | DML statements | Loads and changes rows. | `COPY INTO`, `DELETE FROM`, `INSERT`, `INSERT OVERWRITE DIRECTORY` (two forms), `LOAD DATA`, `MERGE INTO`, `UPDATE`. | GA | `DOCS/sql/language-manual/` |
| D2-029 | `MERGE INTO` | Applies inserts, updates and deletes from a source in one statement. | Clauses: `WHEN MATCHED`, `WHEN NOT MATCHED [BY TARGET]`, `WHEN NOT MATCHED BY SOURCE`, each with an optional condition. `WITH SCHEMA EVOLUTION` adds new source columns. Clauses of one kind run in the written order. | GA | `DOCS/sql/language-manual/delta-merge-into` |
| D2-030 | Query statement and clauses | Reads data. | 24 documented clauses: SELECT, star, table reference, JOIN, WHERE, GROUP BY, HAVING, QUALIFY, ORDER BY, SORT BY, CLUSTER BY, DISTRIBUTE BY, LIMIT, OFFSET, MATCH_RECOGNIZE, PIVOT, UNPIVOT, LATERAL VIEW, TABLESAMPLE, table function call, CTE, set operators, WINDOW, hints. Also `VALUES` and `EXPLAIN`. | GA (`MATCH_RECOGNIZE`: beta) | `DOCS/sql/language-manual/` |
| D2-031 | Recursive CTE | Walks a hierarchy or a graph. | `WITH RECURSIVE name [MAX RECURSION LEVEL n] AS (anchor UNION ALL step)`. Default level limit 100. Result limit 1,000,000 rows. Not legal in UPDATE, DELETE and MERGE. | GA | `DOCS/sql/language-manual/sql-ref-syntax-qry-select-cte` |
| D2-032 | Pipe syntax | Writes a query as a chain of operators. | `FROM t` then a pipe token (vertical bar plus `>`) before each operator, for example `AGGREGATE ... GROUP BY`. Operators apply in any order, any number of times. | GA | `DOCS/sql/language-manual/sql-ref-syntax-qry-pipeline` |
| D2-033 | Data types | Declares column and value types. | 25 types: TINYINT, SMALLINT, INT, BIGINT, DECIMAL(p,s), DECFLOAT(p), FLOAT, DOUBLE, BOOLEAN, STRING, BINARY, DATE, TIME, TIMESTAMP, TIMESTAMP_NTZ, INTERVAL, VOID, ARRAY, MAP, STRUCT, VARIANT, OBJECT, GEOGRAPHY, GEOMETRY, FILE. | GA (DECFLOAT: beta) | `DOCS/sql/language-manual/sql-ref-datatypes` |
| D2-034 | Built-in functions | Computes values in queries. | 825 entries in the alphabetical list. Table rows by category: operators 49, string and binary 102, numeric 110, aggregate 90, array 46, map 20, date and time 112, cast 39, JSON 10, VARIANT 21, CSV and Avro 6, Protobuf 2, XML 11, file 6, read 8, miscellaneous 86, IP 14. The reference also has a page for lambda functions. | GA | `DOCS/sql/language-manual/sql-ref-functions-builtin` |
| D2-035 | Window functions | Ranks rows and computes moving values. | 5 ranking and 5 analytic functions, plus all aggregates with `OVER`. Frame specification, named `WINDOW` clause and `QUALIFY` filter. | GA | `DOCS/sql/language-manual/sql-ref-functions-builtin` |
| D2-036 | Collations | Compares and sorts text by language rules. | Default `UTF8_BINARY`. `UTF8_LCASE` is case-insensitive. `UNICODE` or a locale name uses the ICU library. Modifiers: CS, CI, AS, AI, RTRIM. `SET COLLATION` exists as a statement. | GA | `DOCS/sql/language-manual/sql-ref-collation` |
| D2-037 | AI functions | Calls models from SQL. | 26 rows, for example `ai_query`, `ai_classify`, `ai_extract`, `ai_gen`, `ai_summarize`, `ai_translate`, `ai_forecast`, `ai_parse_document`, `ai_similarity`, `vector_search` and five `vector_*` math functions. They call model endpoints. | unknown | `DOCS/sql/language-manual/sql-ref-functions-builtin` |
| D2-038 | Geospatial | Stores and queries shapes and cells. | Types `GEOMETRY(srid)` and `GEOGRAPHY(srid)`. 101 `st_*` functions in 13 groups (import, export, measurements, constructors, accessors, editors, validation, reference systems, distance, topology, overlay, affine, processing). 39 `h3_*` functions. | unknown | `DOCS/sql/language-manual/sql-ref-st-geospatial-functions`, `DOCS/sql/language-manual/sql-ref-h3-geospatial-functions` |
| D2-039 | Information schema | Reads catalog metadata with SQL. | 48 doc pages of views in `information_schema` (tables, columns, privileges, routines and more). | GA | `DOCS/sql/language-manual/sql-ref-information-schema` |
| D2-040 | Configuration parameters | Changes session behavior. | `ANSI_MODE` (default TRUE for accounts from 2022-10-19), `LEGACY_TIME_PARSER_POLICY`, `MAX_FILE_PARTITION_BYTES`, `READ_ONLY_EXTERNAL_METASTORE`, `STATEMENT_TIMEOUT`, `TIMEZONE`, `USE_CACHED_RESULT`. `SET` and `RESET` change them. | GA | `DOCS/sql/language-manual/sql-ref-parameters` |
| D2-041 | Auxiliary, security and table maintenance statements | Examines objects, grants rights and maintains tables. | 15 DESCRIBE, 27 SHOW, 6 cache, 11 configuration (`CALL`, `EXECUTE IMMEDIATE`, `SET`, `USE`), 9 resource statements (`ADD JAR`, `GET`, `PUT INTO`, `REMOVE`), 12 security statements (`GRANT`, `REVOKE`, `DENY`), 9 Delta statements (`OPTIMIZE`, `VACUUM`, `RESTORE`, `DESCRIBE HISTORY`). | GA | `DOCS/sql/language-manual/` |
| D2-042 | Notebook document and cells | Writes a sequence of code cells and Markdown cells. Adds titles, a table of contents, tags and collapsible headings. | Maximum 10,000 cells. Maximum 6 MB input for each cell. Maximum 100 MB for each notebook. Views: standard, results only, side by side. A notebook has one default language. | GA | `DOCS/notebooks/basic-editing`, `DOCS/notebooks/notebook-limitations` |
| D2-043 | Languages in one notebook | Mixes Python, SQL, Scala and R cells. | A language magic (`%python`, `%r`, `%scala`, `%sql`, `%md`) on the first line sends the cell to the REPL of that language. REPLs do not share variables. They share only files and tables. | GA | `DOCS/notebooks/notebooks-code` |
| D2-044 | Auxiliary magic commands | Runs shell commands, file commands, package installs and profilers. | `%sh` (driver only, `-e` fails on error), `%fs`, `%pip`, `%uv pip`, `%run`, `%skip`, `%tensorboard`, `%set_cell_max_output_size_in_mb`, `%%profile`, `%%oprofile`. One cell magic for each cell, on the first line. IPython automagic is on. | GA | `DOCS/notebooks/notebooks-code` |
| D2-045 | Cell execution control | Runs a cell, selected text, selected cells, all, all above or all below. Interrupts a run. | On runtime 14.0 and later the cells run as a batch and an error stops the batch. `%skip` skips a cell. A SQL cell can run in parallel in a new session ("Run now"). The browser shows a notification at the end. | GA | `DOCS/notebooks/run-notebook` |
| D2-046 | Compute attachment | Attaches the notebook to a cluster, to serverless compute or to a SQL warehouse. | Serverless is the default in Unity Catalog workspaces. A warehouse runs only SQL and Markdown cells and must be pro or serverless. Editor help (autocomplete, format, debugger) needs an active session. | GA | `DOCS/notebooks/notebook-compute` |
| D2-047 | Session restore for serverless notebooks | Gets variables back after an idle stop. | Before the stop, the service writes a snapshot: Python state with pickle and cloudpickle, Spark session state through Spark Connect session migration. The snapshot is in workspace storage for about one month. Limits: Spark state of 50 MB and 4 days. | preview (experimental setting) | `DOCS/notebooks/notebook-compute` |
| D2-048 | SQL cell result as a DataFrame | Uses the result of a SQL cell in later Python or SQL cells. | Each SQL cell assigns its result to `_sqldf`. `%sql --name <identifier>` gives a custom name (runtime 18.2 and later). Not available on SQL warehouses. | GA | `DOCS/notebooks/notebooks-code` |
| D2-049 | Widgets and parameters | Adds input controls and reads their values in code. | Four types: text, dropdown, combobox, multiselect. Values are strings. API `dbutils.widgets.*` or SQL `CREATE WIDGET`. SQL reads a value as `:name`. On change: run notebook, run accessed commands (default) or do nothing. ipywidgets also work. | GA | `DOCS/notebooks/widgets`, `DOCS/notebooks/ipywidgets` |
| D2-050 | Results table | Sorts, filters, searches, formats, copies and downloads a tabular result. | The table shows 10,000 rows or 2 MB, the smaller of the two. Filters apply to the shown rows or to the full dataset. Copy formats: CSV, TSV, Markdown. Download: CSV, and Excel on serverless and warehouses. | GA | `DOCS/notebooks/notebook-outputs` |
| D2-051 | Visualizations (notebook and SQL editor) | Adds charts to a result. | 20 types: area, bar, bubble, box, cohort, combo, counter, funnel, heatmap, histogram, line, choropleth map, marker map, pie, pivot table, sankey, scatter, sunburst, table, word cloud. Aggregation in the chart uses the full dataset. | GA | `DOCS/visualizations/visualization-types`, `DOCS/visualizations/` |
| D2-052 | Data profile | Gets summary statistics and histograms for a DataFrame. | "+ > Data Profile" on a `display()` result runs a new command that computes the profile. `dbutils.data.summarize` does the same from code. | GA | `DOCS/notebooks/eda-tutorial`, `DOCS/dev-tools/databricks-utils` |
| D2-053 | Notebook dashboards | Shows selected cell outputs as a presentation page. | The dashboard points to cell outputs. A cleared output clears the dashboard item. Maximum 1,000 dashboards for each notebook. Charts of SQL cells can also go to an AI/BI dashboard. | GA | `DOCS/notebooks/dashboards` |
| D2-054 | Version history | Views, names, restores and deletes old versions. | The service saves revision snapshots automatically. A side-by-side diff shows changes. "Clear history" is permanent. | GA | `DOCS/notebooks/notebook-version-history` |
| D2-055 | Collaboration: co-edit and comments | Edits a cell at the same time as other users. Comments on selected code and mentions users. | Each user sees the edits of the others. The protocol is not documented. Mentions send email. A mention of Genie Code gets an AI reply in the thread. Maximum 1,000 comments. | GA | `DOCS/notebooks/notebooks-collaborate` |
| D2-056 | Notebook permissions | Shares a notebook with a permission level. | Five levels: NO PERMISSIONS, CAN READ, CAN RUN, CAN EDIT, CAN MANAGE. A notebook inherits the ACL of its folder. See the matrix in section 5. | GA | `DOCS/notebooks/notebooks-collaborate` |
| D2-057 | Schedule a notebook as a job | Creates a job with a schedule from the notebook page. | Simple interval or cron. The user selects compute. Job parameters set widget values by name. The notebook page can show the last successful run. | GA | `DOCS/notebooks/schedule-notebook-jobs` |
| D2-058 | Modular code | Reuses code from other notebooks and files. | `%run path` runs a notebook inline in the same scope. `dbutils.notebook.run(path, timeout, args)` starts a new job and returns one string. Python `import` reads `.py` workspace files. | GA | `DOCS/notebooks/notebook-workflows`, `DOCS/notebooks/share-code` |
| D2-059 | Debugger | Sets breakpoints and steps through Python code. | Python only. Step over, into and out. A debug console evaluates expressions (15-second limit). It can step into workspace files but not into libraries. No other command runs in a debug session. | GA | `DOCS/notebooks/debugger` |
| D2-060 | Variable explorer and environment panel | Sees the current Python variables and the installed libraries. | A side panel lists the Python variables and their values (runtime 12.2 and later). The debugger uses the same panel. A second panel lists notebook-scoped, cluster and runtime libraries. | GA | `DOCS/notebooks/basic-editing` |
| D2-061 | Editor assistance | Completes, formats and navigates code. | Autocomplete that uses catalog metadata, go to definition, find and replace in many files, multiple cursors, code folding, command palette, execution minimap, schema browser, web terminal. Formatters: Black for Python, a custom formatter for SQL. | GA (Black: preview) | `DOCS/notebooks/notebook-editor`, `DOCS/notebooks/notebooks-code` |
| D2-062 | File formats, import and export | Stores notebooks in Git and moves them between systems. | Two stored formats: IPYNB (default) and source. Import and export formats: source, HTML, DBC archive, IPYNB, R Markdown. Limits: 100 MB for IPYNB, 10 MB for the others. | GA | `DOCS/notebooks/notebook-format`, `DOCS/notebooks/notebook-export-import` |
| D2-063 | Output limits | Controls the size of cell output. | Default 10 MB for each cell, adjustable from 1 to 20 MB. The output is truncated at the limit. Older runtimes discard all the output. Job clusters permit 30 MB for each notebook. | GA | `DOCS/notebooks/notebook-limitations` |
| D2-064 | Databricks Utilities (`dbutils`) | Calls platform functions from code. | Modules: `credentials`, `data`, `fs` (cp, head, ls, mkdirs, mv, put, rm, mounts), `jobs.taskValues`, `library`, `notebook` (run, exit), `secrets` (get, getBytes, list, listScopes), `widgets`. Python and Scala only. | GA | `DOCS/dev-tools/databricks-utils` |
| D2-065 | AI assistance in notebooks (Genie Code) | Asks for code, a fix or an explanation. Lets an agent edit and run cells. | Inline prompt (Cmd+I), side panel, slash commands (`/doc`, `/explain`, `/fix`, `/findTables`, `/findQueries`, `/optimize`), inline suggestions, quick fix. The agent plans, edits cells, runs them and reads outputs with user approval. | GA (paid from 2026-07-08) | `DOCS/notebooks/code-assistant`, `DOCS/notebooks/ds-agent` |
| D2-066 | Workspace browser and objects | Organizes notebooks, files, queries, dashboards and alerts in folders. Moves, deletes and restores objects. | A tree of objects with ACLs that a folder gives to its children. Limits: folder depth 25, 10,000 children for each folder, name length 500 characters. | GA | `DOCS/workspace/workspace-objects`, `DOCS/resources/limits` |
| D2-067 | Workspace files | Stores code modules, configuration and small data files next to notebooks. | Any file type, 500 MB maximum for each file. Python imports use relative paths. The working directory is the directory of the notebook (runtime 14.0 and later). Executors cannot write these files. | GA | `DOCS/files/workspace`, `DOCS/resources/limits` |
| D2-068 | Search | Finds tables, notebooks, queries, dashboards, alerts, files, folders, jobs and Git folders. | One search box over workspace objects and Unity Catalog tables. AI-generated table and column comments feed the search. With customer-managed keys, notebook and query contents are not in the index. | GA | `DOCS/search/` |
| D2-069 | Git folders | Clones a remote repository into the workspace and does Git operations from the UI. | Operations: clone, create branch, switch branch, commit and push, pull, merge, rebase, reset, resolve conflicts, sparse checkout. Providers: GitHub, GitLab, Bitbucket, Azure DevOps, and self-managed servers through a proxy. Tracked assets: notebooks, files, queries, dashboards, alerts. A newer mode gives full Git CLI access. | GA (queries, dashboards, alerts: preview) | `DOCS/repos/git-operations-with-repos`, `DOCS/repos/supported-artifact-types`, `DOCS/repos/limits` |
| D2-070 | AI/BI dashboard | Builds a multi-page report on a canvas. Asks an agent to build it or to import a Tableau or Power BI file. | A dashboard has a draft and a published version. Limits: 15 pages, 100 widgets for each page, 100 datasets. The file format is `.lvdash.json`. A published dashboard has a companion Genie agent for questions. | GA | `DOCS/dashboards/concepts`, `DOCS/dashboards/limits`, `DOCS/dashboards/manage/import-bi` |
| D2-071 | Dashboard datasets | Defines the data of a dashboard. | Sources: SQL query, table or view, metric view, local metric view, uploaded file. Queries must be read-only and legal inside a wrapper query. A result of 100,000 rows and 100 MB or less goes to the browser. A larger dataset stays on the warehouse. | GA | `DOCS/dashboards/manage/data-modeling/datasets`, `DOCS/dashboards/caching` |
| D2-072 | Chart and widget types | Adds visualizations, text and images to a page. | 22 chart types: area, bar, box, bubble, choropleth map, cohort, combo, counter, custom (Vega-Lite JSON), funnel, gantt, heatmap, histogram, line, path map, pie, pivot, point map, sankey, scatter, table, waterfall. Charts render 15,000 rows maximum; tables render 100,000. | GA (custom: preview) | `DOCS/dashboards/manage/visualizations/types`, `DOCS/dashboards/limits` |
| D2-073 | Filters, cross-filter and drill-through | Lets a viewer change what the dashboard shows. | Six filter widgets: multiple values, single value, date picker, date range, text entry, range slider. Scopes: global, page, widget (static). A click on a chart filters other charts or opens a target page with filters. Field filters cascade by default. | GA | `DOCS/dashboards/manage/filter-types`, `DOCS/dashboards/manage/filters/` |
| D2-074 | Dashboard parameters | Puts a viewer value into the dataset SQL before aggregation. | `:name` markers in the dataset query. Types: String, Date, Date and Time, Numeric (Decimal or Integer). Options: multiple selections, a value list of 50 maximum, a list from a query. A parameter change always runs the query again. | GA | `DOCS/dashboards/manage/filters/parameters` |
| D2-075 | Custom calculations | Adds measures and dimensions without a change to the dataset SQL. | Calculated measures (aggregates, `AGGREGATE OVER` for time ranges) and calculated dimensions. Level-of-detail expressions. Maximum 200 for each dataset. | GA | `DOCS/dashboards/manage/data-modeling/custom-calculations/` |
| D2-076 | Dashboard cache and dataset materialization | Gets fast page loads. | A 24-hour cache holds dataset results. A data change does not invalidate it. Only a schedule refreshes it reliably. A cache hit does not start the warehouse. Materialization (Beta) stores dataset results in managed tables on a schedule. | GA (materialization: beta) | `DOCS/dashboards/caching`, `DOCS/dashboards/materialization` |
| D2-077 | Publish and share | Publishes a snapshot and gives it to users and groups. | The publisher selects "share data permissions" (queries run as the publisher or as a service principal) or "individual data permissions" (queries run as the viewer). Account users without workspace access can view. The published version changes only at the next publish. | GA | `DOCS/dashboards/share/share` |
| D2-078 | Schedules and subscriptions | Refreshes the dashboard on a schedule and sends snapshots. | Quartz cron schedule with time zone. Each run executes all dataset SQL and fills the cache. Subscribers get email, Slack or Teams messages with PDF pages and CSV, TSV or Excel data. Attachment limit 24 MB. | GA | `DOCS/dashboards/share/schedule-subscribe`, `DOCS/dashboards/limits` |
| D2-079 | Embedding | Shows a dashboard in another web page. | Basic: an iframe; the viewer signs in; an admin lists the allowed domains. External users: the host server gets a service-principal OAuth token, calls `/tokeninfo`, makes a user-scoped token, and the page uses `@databricks/aibi-client`. Dataset SQL reads `__aibi_external_value`. Limit: 20 dashboard loads each second. | GA | `DOCS/dashboards/share/embedding/`, `DOCS/dashboards/share/embedding/external-embed` |
| D2-080 | Dashboards as code | Creates, changes and deploys dashboards without the UI. | REST API `lakeview/v1`: create, get, list, update, trash, publish, unpublish, migrate, revert, schedules, subscriptions. Bundle resource `dashboard` and `bundle generate dashboard`. Export and import of `.lvdash.json`. Publish and schedule settings are not in Git. | GA | `API/lakeview/v1`, `DOCS/dashboards/automate/` |
| D2-081 | Alerts | Runs a query on a schedule and sends a notification when a condition is true. | An alert owns its query. Condition: the first value or an aggregate of one column, an operator and a threshold. States: OK, TRIGGERED, ERROR. Destinations: users, email, Slack, Teams, PagerDuty, webhook. Options: repeat frequency, notify on OK, empty-result state, message template. Maximum 250 active runs in a workspace. | GA (legacy alerts: deprecated API) | `DOCS/sql/user/alerts/`, `DOCS/sql/user/alerts/create`, `API/alerts/v2` |
| D2-082 | Genie Agents (natural language to SQL) | A business user asks a question in plain language and gets SQL, a result table and a chart. | An author configures: up to 50 tables, views or metric views; a pro or serverless warehouse; text instructions (100 maximum); example SQL; SQL functions as "trusted assets"; a knowledge store (descriptions, synonyms, join relationships, SQL expressions, sampled column values); benchmarks. Agent mode runs many queries and writes a report. | GA | `DOCS/genie-agents/concepts`, `DOCS/genie-agents/set-up`, `DOCS/genie-agents/tune-quality` |
| D2-083 | Genie Agents API | Puts the chat into other applications and deploys agents by CI/CD. | `genie/v1`: start conversation, send message, get message, execute attachment query, get query result, download full result, feedback, comments. Management: create, get, list, update, trash with a `serialized_space` JSON (version 2). Benchmark runs: create, get, list results. | GA | `API/genie/v1`, `DOCS/genie-agents/conversation-api` |
| D2-084 | AI/BI and Genie administration | An administrator controls who can use dashboards and Genie and how. | Account and workspace switch "Partner-powered AI features" enables all Genie products. Settings: access types (workspace user, consumer, account user), embed domain allow-list, subscription controls, Slack and Teams setup, download controls, ownership transfer, audit logs, Genie cost budgets. | GA | `DOCS/ai-bi/admin/`, `DOCS/genie-agents/set-up`, `DOCS/genie/budgets` |
| D2-085 | Metric views | Defines business measures one time and queries them by any dimension. | A Unity Catalog object with a YAML body: `version`, `source`, `joins`, `fields`, `measures`, `filter`, `parameters`, `materialization`. Queries must use `MEASURE(name)` and cannot use `SELECT *`. Optional materialized views give aggregate-aware query rewrite. | GA | `DOCS/uc-semantics/metric-views/`, `DOCS/uc-semantics/metric-views/yaml-reference` |
| D2-086 | Semantic metadata and BI compatibility | Adds business context for people and agents. Queries metric views from external BI tools. | Agent metadata in metric views (synonyms, display names, formats), domains and subdomains, governed pages, table wikis, certified and deprecated flags, relationships between metric views. BI compatibility mode rewrites the SQL of a BI tool for measures. | GA (wikis, relationships, BI mode: beta) | `DOCS/uc-semantics/`, `DOCS/partners/bi/bi-metric-view` |
| D2-087 | REST API | Automates each product function. | The machine-readable index has 96 group-and-version sections and 1,619 entries (operations and objects). Each page gives the HTTP method, path, fields, launch stage and OAuth scope. Lists use token pagination. Each endpoint has a rate limit. | GA | `API/llms.txt`, `DOCS/resources/limits` |
| D2-088 | CLI | Calls the API from a terminal or a script. | An open-source Go binary. About 130 top-level command groups in 22 categories, plus 39 `account` subgroups. `databricks api` sends a raw request. It also runs in the web terminal of the workspace. Version 1.x in 2026. | GA | `DOCS/dev-tools/cli/commands`, `GH/databricks/cli` |
| D2-089 | SDKs | Calls the API from code. | Python (`WorkspaceClient`, `AccountClient`), Java (`com.databricks`), Go (`databricks.NewWorkspaceClient`), JavaScript (`@databricks/sdk-*` packages). An R SDK comes from Databricks Labs. | GA (R: Labs) | `DOCS/dev-tools/sdks` |
| D2-090 | Unified authentication | Configures credentials one time for all tools. | Environment variables (`DATABRICKS_HOST`, `DATABRICKS_CLIENT_ID`, ...) and profiles in `.databrickscfg`. Methods: OAuth token federation (recommended), OAuth M2M for service principals, OAuth U2M for users, personal access tokens (legacy). | GA | `DOCS/dev-tools/auth/`, `DOCS/dev-tools/auth/unified-auth` |
| D2-091 | Declarative Automation Bundles | Describes a project and its resources in YAML and deploys it to a workspace. | `databricks.yml` with keys `bundle`, `include`, `variables`, `resources`, `targets`, `artifacts`, `permissions`, `presets`, `run_as`, `scripts`, `sync`, `workspace`. Commands: init, validate, plan, deploy, run, destroy, generate, summary, sync, open, schema, deployment bind and unbind. The engine calls the API directly (no Terraform from CLI 1.20.0). | GA | `DOCS/dev-tools/bundles/`, `DOCS/dev-tools/bundles/direct`, `DOCS/dev-tools/cli/bundle-commands` |
| D2-092 | Bundle resource types | Declares each resource of a project. | 43 types: alert, app, catalog, cluster, cluster_policy, dashboard, data_quality_monitor, database_catalog, database_instance, experiment, external_location, feature, feature_spec, genie_space, instance_pool, job, job_run, materialization_set, mcp_service, model, model_provider_service, model_service, model_serving_endpoint, pipeline, 9 `postgres_*` types, quality_monitor, registered_model, schema, secret, secret_scope, sql_warehouse, synced_database_table, vector_search_endpoint, vector_search_index, volume. Keys are the fields of the REST create request. | GA | `DOCS/dev-tools/bundles/resources` |
| D2-093 | Bundle targets and deployment modes | Deploys one definition to development and production with different settings. | Each target can override all settings. `mode: development` adds a `[dev user]` name prefix, pauses schedules, permits concurrent runs and disables the deploy lock. `mode: production` validates the Git branch, `run_as` and permissions. `presets` change each of these behaviors. | GA | `DOCS/dev-tools/bundles/deployment-modes` |
| D2-094 | Databricks Connect | Runs DataFrame code from a local IDE or application on remote compute. | A thin client on Spark Connect: gRPC with unresolved logical plans and Arrow. Local code runs locally. DataFrame operations and UDFs run on the remote compute. Python, Scala and R. No RDD, no SparkContext, no `display()`. | GA | `DOCS/dev-tools/databricks-connect/`, `DOCS/dev-tools/databricks-connect/python/limitations` |
| D2-095 | IDE extension and SSH tunnel | Develops in Visual Studio Code or Cursor against a workspace. | The extension gives a bundle UI, runs a file on a cluster or as a job, debugs with Databricks Connect, runs notebook cells and synchronizes local files to the workspace. An SSH tunnel to compute is in Beta. | GA (SSH: beta) | `DOCS/dev-tools/vscode-ext/`, `DOCS/dev-tools/ssh-tunnel` |
| D2-096 | Terraform provider | Manages workspaces and cloud resources as code. | A provider that maps REST resources to Terraform resources. The docs recommend it for cloud-level and administrator resources, and bundles for jobs, pipelines and notebooks. | GA | `DOCS/dev-tools/terraform/` |
| D2-097 | CI/CD guidance | Builds a release flow for code and resources. | Documented flow: version in Git, code, build, deploy with bundles, test with pytest, run, monitor. Integrations: GitHub Actions, Azure DevOps, Jenkins, OIDC workload identity federation, Git webhooks that deploy an app on push. | GA | `DOCS/dev-tools/ci-cd/` |
| D2-098 | App runtime | Deploys a Python or Node.js web application in the workspace. | Ubuntu 22.04, Python 3.11 in a virtual environment, Node.js 22. `app.yaml` has `command`, `env` (with `valueFrom` for resources) and `health_check`. Default command: `python <first .py file>` or `npm run start`. The app listens on `DATABRICKS_APP_PORT`. Frameworks in the docs: Streamlit, Dash, Gradio, Flask, FastAPI, React, Angular, Svelte, Express. | GA | `DOCS/dev-tools/databricks-apps/app-runtime`, `DOCS/dev-tools/databricks-apps/system-env` |
| D2-099 | App compute and scale | Selects the size and the instance count of an app. | Sizes: Medium (2 vCPU, 6 GB), Large (4 vCPU, 12 GB), XLarge (12 vCPU, 48 GB). Horizontal scale: 1 to 5 instances with best-effort session affinity and a rolling deployment. States: Running, Stopped, Crashed. Maximum 100 apps in a workspace. | GA | `DOCS/dev-tools/databricks-apps/compute-size`, `DOCS/dev-tools/databricks-apps/horizontal-scaling` |
| D2-100 | App authorization | Controls what the app and its users can access. | Each app gets its own service principal; the runtime injects `DATABRICKS_CLIENT_ID` and `DATABRICKS_CLIENT_SECRET`. User authorization forwards the user's access token with declared scopes. Request headers: `X-Forwarded-User`, `X-Forwarded-Email`, `X-Forwarded-Preferred-Username`, `X-Real-Ip`, `X-Request-Id`. | GA | `DOCS/dev-tools/databricks-apps/auth`, `DOCS/dev-tools/databricks-apps/http-headers` |
| D2-101 | App resources | Connects an app to platform services without IDs in the code. | 14 resource types with permission levels: app, Genie Agent, Lakebase database, job, MLflow experiment, model serving endpoint, Unity Gateway model service, secret, SQL warehouse, Unity Catalog connection, table, function, volume, AI Search index. The service grants the permission to the app service principal. | GA | `DOCS/dev-tools/databricks-apps/resources` |
| D2-102 | Lakebase project model | Creates a managed Postgres database. | Hierarchy: project, branch, endpoint (compute), database, role. Postgres 16, 17, 18 (default) and 19. About 50 extensions. Limits: 1,000 projects in a workspace; 500 branches, 500 databases and 500 roles for each parent. API group `postgres/v1`. | GA | `DOCS/oltp/projects/core-concepts`, `DOCS/oltp/projects/manage-projects`, `API/postgres/v1` |
| D2-103 | Separation of compute and storage | Gets durable storage that does not depend on one machine. | Stateless Postgres streams WAL to safekeepers, which replicate it with a Paxos quorum. Pageservers read the WAL, make page versions for a given LSN and write them to S3. A commit completes when a quorum of safekeepers has the record. | GA | `DOCS/oltp/projects/architecture` |
| D2-104 | Autoscaling compute | Sets a minimum and a maximum size. | Sizes are in Compute Units (1 CU is about 2 GB RAM). Range 0.5 to 64 CU, with maximum minus minimum of 16 CU or less. Signals: CPU load, memory use, working-set size. No restart inside the range. Fixed sizes exist from 65 to 112 CU. | GA | `DOCS/oltp/projects/autoscaling`, `DOCS/oltp/projects/manage-computes` |
| D2-105 | Scale to zero | Pays nothing for an idle database. | The compute suspends after an idle time (default 24 hours, range 60 seconds to 7 days). A new connection starts it in a few hundred milliseconds. Session state is lost. Only for a maximum size of 32 CU or less. | GA | `DOCS/oltp/projects/scale-to-zero` |
| D2-106 | Branches | Makes an isolated copy of a database in seconds for development or tests. | Copy-on-write: a child shares the pages of its parent and stores only changes. A branch starts from now or from a past time. "Reset" makes a child equal to its parent again. Roles and databases are also isolated. One protected branch; three root branches maximum. | GA | `DOCS/oltp/projects/branches` |
| D2-107 | Restore: point in time and snapshots | Recovers from a bad change. | Point-in-time restore makes a new root branch from any time in the history window (30 days maximum). A snapshot is an instant capture of a root branch; 10 manual snapshots maximum; schedules exist. | GA | `DOCS/oltp/projects/point-in-time-restore`, `DOCS/oltp/projects/snapshots` |
| D2-108 | Read replicas | Sends read queries to other computes. | A replica is a read-only compute on the same storage, so no data copy occurs. It is asynchronous and eventually consistent. Six replicas maximum for each branch. | GA | `DOCS/oltp/projects/read-replicas` |
| D2-109 | High availability and disaster recovery | Keeps the database available after a failure. | HA: one primary and one to three secondaries in other zones, automatic promotion, the same host name. DR: periodic replication to a secondary workspace in another region with manual failover; a "recovery branch" keeps transactions that were not replicated. | GA (DR: unknown) | `DOCS/oltp/projects/high-availability`, `DOCS/oltp/projects/core-concepts` |
| D2-110 | Connections: authentication and pool | Connects applications with standard Postgres drivers. | Two methods: OAuth tokens for workspace identities (refresh each hour) or native Postgres password roles. A built-in PgBouncer in transaction mode accepts 10,000 client connections. Maximum connections depend on size (218 at 1 CU). | GA | `DOCS/oltp/projects/authentication`, `DOCS/oltp/projects/connection-pooling` |
| D2-111 | Synced tables (lake to Postgres) | Serves lakehouse tables to applications with low latency. | A managed pipeline copies a Unity Catalog table into a read-only Postgres table. Modes: Snapshot (full copy), Triggered (incremental on demand), Continuous (stream, 15-second minimum). Incremental modes need a change data feed on the source. Each sync uses up to 16 connections. | GA | `DOCS/oltp/projects/sync-tables` |
| D2-112 | Lakebase Change Data Feed (Postgres to lake) | Stores each insert, update and delete as rows in a Delta table. | The service reads the WAL and writes batches about each 15 seconds to tables named `lb_<table>_history` with `_pg_change_type`, LSN, transaction ID and timestamp. Source tables need `REPLICA IDENTITY FULL`. | preview | `DOCS/oltp/projects/lakebase-cdf` |
| D2-113 | Registration in Unity Catalog | Queries Postgres data together with lakehouse tables. | Registration makes a read-only catalog that mirrors the schemas and tables of one Postgres database. Governance, lineage and audit apply. | GA | `DOCS/oltp/projects/register-uc` |
| D2-114 | Data API | Reads and writes rows over HTTP without a backend. | A PostgREST-compatible interface: GET, POST, PATCH, PUT and DELETE on each table, and POST for functions as RPC. | unknown | `DOCS/oltp/projects/data-api` |
| D2-115 | Lakebase Search | Does vector, keyword and hybrid search in Postgres. | Extensions: `lakebase_vector` (ANN index with IVF partitions and RaBitQ quantization, pgvector types), `lakebase_text` (BM25 index, Block-Max WAND top-K), `lakebase_tokenizer`. | unknown | `DOCS/oltp/projects/lakebase-search` |
| D2-116 | Lakebase operations tools | Monitors and moves data. | Doc pages exist for metrics, active queries, `pg_stat_statements`, OpenTelemetry export, AI insights, logical replication, `pg_dump` and restore, a SQL editor and a table editor. I read only the titles. | unknown | `DOCS/oltp/projects/monitor` |
| D2-117 | Lakewatch | Security teams find threats in log data. | A SIEM on the lakehouse: log ingest, parsers to standard fields, SQL detection rules (scheduled and streaming), alerts that group signals, outbound destinations. | beta | `DOCS/lakewatch/introduction-to-lakewatch/` |
| D2-118 | Omnigent | Developers run coding agents with common sessions, policies and tools. | An open-source "meta-harness" over Claude Code, Codex, Cursor and Pi. Databricks hosts a managed server with workspace identity, model access and sandboxes. | beta | `DOCS/omnigent/` |
| D2-119 | Voices | Readers get guides from employees. | A doc section of personal posts (5 pages). It is content, not a product. | unknown (content, not a product) | `DOCS/voices/` |
| D2-120 | Unity Gateway | Teams get governed access to models, MCP servers, tools and skills. | One control plane (formerly AI Gateway) that routes inference to hosted or external models, tracks cost, sets budgets, masks PII and writes audit logs. | GA | `DOCS/unity-gateway/` |
| D2-121 | Artifact Registry | Stores container images as governed catalog objects. | Images have names `catalog.schema.artifact:tag`. Standard Docker commands push them. Unity Catalog privileges control access. An automatic conversion decreases pull latency. | preview | `DOCS/artifact-registry/` |
| D2-122 | Genie ZeroOps | Data teams get root-cause analysis without a prompt. | A background agent that finds failed jobs, failed pipelines and stale tables, finds the cause and proposes a fix. It can push the fix to a Git branch on request. | beta | `DOCS/zeroops/` |
| D2-123 | Agent skills | External coding assistants learn Databricks tasks. | Markdown skill files in the open Agent Skills format. `databricks aitools install` installs them for the detected assistants. | unknown | `DOCS/agent-skills/` |
| D2-124 | Genie One | Business users ask questions and open dashboards and apps in one simple UI. | A chat front end (formerly Databricks One) that selects a Genie Agent or data asset, runs SQL as the user and cites sources. Clients: web, mobile, desktop, Chrome new tab, Slack. API group `genie-one/v1`. | GA | `DOCS/genie-one/`, `API/genie-one/v1` |
| D2-125 | Genie Code (platform agent) | Developers delegate multi-step data work in the workspace or in a terminal. | An autonomous agent (formerly Databricks Assistant) in notebooks, SQL editor, pipeline editor, dashboards and MLflow. A classifier approves tool actions by default. Extensions: MCP servers, skills, memory, custom instructions, a local CLI. | GA (paid from 2026-07-08) | `DOCS/genie-code/` |
| D2-126 | Partner Connect | Connects a partner product to the workspace in a few clicks. | The service makes a SQL warehouse, a service principal and a personal access token and gives the details to the partner. Eight categories: ingestion (6 partners), preparation and transformation (4), machine learning (3), BI (7), reverse ETL (2), security (2), data governance (5), semantic layer (2). | GA | `DOCS/partner-connect/`, `DOCS/integrations/` |
| D2-127 | BI tool connectors | Uses external BI tools on warehouse data. | Doc pages for Power BI (desktop, service, ADBC driver, SSO), Tableau, Looker, Looker Studio, Hex, Mode, MicroStrategy, Preset, Qlik Sense, Sigma, ThoughtSpot. All connect to a SQL warehouse through JDBC, ODBC or ADBC. | GA | `DOCS/partners/bi/power-bi/`, `DOCS/integrations/jdbc-odbc-bi` |
| D2-128 | dbt | Runs dbt projects on a warehouse or a cluster. | dbt Core with the `dbt-databricks` adapter (version 1.8.0 or later is recommended) or dbt Cloud. The profile has a server host name and an HTTP path. Queries get the tag `@@dbt_model_name`. | GA | `DOCS/partners/prep/dbt`, `DOCS/sql/user/queries/query-tags` |
| D2-129 | Office connectors | Reads and writes lakehouse data from spreadsheets and office tools. | Excel add-in and Google Sheets connector: browse, import, query, scheduled refresh, write-back, Genie. Also Power Platform (Power Apps, Power Automate, Copilot Studio), Teams and Microsoft 365 Copilot pages. | GA (Excel architecture page: preview) | `DOCS/integrations/excel/`, `DOCS/integrations/google-sheets/`, `DOCS/integrations/msft-power-platform/` |

### 3.1 The nine small sections in three lines each

**Lakewatch** (Beta, 63 pages, D2-117)
- A security information and event management (SIEM) product on the lakehouse.
- It ingests logs through API connectors, cloud storage paths or existing tables. Parsers normalize 24 documented sources (for example CloudTrail, Okta, CrowdStrike, GitHub).
- SQL detection rules (scheduled or streaming) make signals. Alerts group signals and go to Jira, ServiceNow, Tines or a webhook.

**Omnigent** (Beta, 3 pages, D2-118)
- An open-source "coding agent meta-harness" that wraps Claude Code, Codex, Cursor, Pi and custom agents.
- One YAML file defines an agent. One line changes the harness or the model. Policies and sandboxes control the agent.
- Databricks hosts the server, gives models through Unity Gateway and gives "Databricks Sandboxes" (API group `sandbox/v1`).

**Voices** (5 posts, D2-119)
- A doc section where employees publish their own guides and examples.
- Current posts: managed disaster recovery network, secure Excel reports, Glue vended credentials, bundles with Azure DevOps, syslog to Lakewatch.
- It adds no product capability.

**Unity Gateway** (5 pages, D2-120)
- The new name of AI Gateway: one control plane for model inference, tools, MCP servers and skills.
- It routes requests to Databricks-hosted models or to external providers with customer keys (OpenAI, Anthropic, Amazon Bedrock, Azure Foundry).
- It tracks use and cost, sets budgets and spend limits, masks PII and keeps audit logs.

**Artifact Registry** (Public Preview, 3 pages, D2-121)
- A container image registry inside Unity Catalog.
- An artifact has a three-level name and mutable tags; a digest identifies an immutable version.
- "Image acceleration" converts a pushed image to a format with lower pull latency for supported workloads.

**Genie ZeroOps** (Beta, 2 pages, D2-122)
- A background agent that monitors jobs, pipelines and tables without a prompt.
- Three steps: detection, root cause analysis (code change, schema change, upstream failure), resolution.
- It links to the source and can push a fix to a Git branch so that the user opens a pull request.

**Agent skills** (1 page, D2-123)
- Skill files that teach external coding assistants (Claude, GitHub Copilot) how to do Databricks tasks.
- They follow the open Agent Skills format: Markdown with front matter.
- The CLI group `aitools` installs them globally or for one project.

**Genie One** (28 pages, D2-124)
- The simple UI for business users, formerly Databricks One.
- A chat finds the correct Genie Agent or asset, writes and runs SQL as the user, and cites its sources.
- It also makes documents, slides (Beta) and scheduled tasks, and has mobile, desktop, Chrome and Slack clients.

**Genie Code** (15 pages, D2-125)
- The AI coding and data agent for developers, formerly Databricks Assistant.
- It plans, reads catalog metadata, edits and runs code, reads outputs and corrects errors, inside the user's permissions.
- It has MCP connectors, skills, memory, a terminal CLI, and pay-as-you-go billing from 2026-07-08.

## 4. User-facing surface

### 4.1 REST API groups

The index `API/llms.txt` has 96 group-and-version sections. The version in the index name is a doc version, not always the URL version (for example `command-execution/v2` uses `/api/1.2/`).

All groups: access-management, agent-kit, ai-functions, ai-gateway, ai-search, alerts (v1, v2), apps, authentication, billable-usage-download, budget-policy, budgets, clean-rooms, cluster-libraries, cluster-policies, clusters, command-execution, data-classification, data-quality, database, disaster-recovery, domains, environments, experiments, features, files (v2, v3), genie-one, genie, git-credentials, global-init-scripts, iam, instance-pools, instance-profiles, jobs, key-configurations, knowledge-assistants, knowledge, lakeview, lakewatch, log-delivery, marketplaces, model-registry, model-serving-query, model-serving, networking, notification-destinations, o-auth, pipelines, policy-families, postgres, queries, query-history, repos, sandbox, scim, secrets, settings, sharing, software-artifacts, statement-execution (v1, v2), storage-configurations, supervisor-agents, tag-assignments, tag-policies, token-management, tokens, 23 `uc-*` groups (abac-policies, artifact-allowlists, catalogs, connections, credentials, entity-tag-assignments, external-lineage, external-locations, external-metadata, functions, grants, metastores, online-tables, registered-models, resource-quotas, rfa, schemas, secrets, system-schemas, tables, volumes, wikis, workspace-bindings), usage-dashboards, vector-search, warehouses, workspace-files, workspaces.

Operations of the groups in this area:

- `statement-execution/v1`: `POST /api/2.0/sql/statements`; `GET /api/2.0/sql/statements/{statement_id}`; `POST .../{statement_id}/cancel`; `GET .../{statement_id}/result/chunks/{chunk_index}`.
- `statement-execution/v2`: the same four operations below `/api/2.0/sql/warehouses/{warehouse_id}/statements`.
- `warehouses/v1`: create, edit, delete, get, list, start, stop; get and set workspace warehouse configuration; create, get, list, update, delete default-warehouse-override. Create fields: `name`, `cluster_size`, `min_num_clusters`, `max_num_clusters`, `auto_stop_mins`, `tags`, `spot_instance_policy`, `enable_photon`, `channel`, `enable_serverless_compute`, `warehouse_type`, `statement_timeout`, `max_dbu` (Beta).
- `queries/v1`: create, get, list, update (PATCH), trash. Path `/api/2.0/sql/queries`.
- `query-history/v1`: `GET /api/2.0/sql/history/queries`.
- `alerts/v1` and `alerts/v2`: create, get, list, update, trash.
- `lakeview/v1`: dashboard create, get, list, update, trash, publish, unpublish, get published, migrate, revert, published token info; schedule create, get, list, update, delete; subscription create, get, list, delete.
- `genie/v1`: space create, get, list, update, trash; chat start conversation, send message, get message, list messages, delete; attachment query execute and result; full-result download start and status; agent mode create response, list items, cancel; benchmark run create, get, list, results; comments; feedback.
- `genie-one/v1`: create response, get response, get, list and delete conversation, list conversation items.
- `workspace-files/v1`: import, export, list, get-status, mkdirs, delete.
- `repos/v1`: create, get, list, update, delete. `git-credentials/v1`: create, get, list, update, delete.
- `command-execution/v2`: `POST /api/1.2/contexts/create`, `contexts/destroy`, `GET contexts/status`, `POST commands/execute`, `commands/cancel`, `GET commands/status`.
- `apps/v1`: app create, get, list, update, delete, start, stop; deployment create, get, list; asynchronous update; thumbnail; app spaces; deployment scan findings.
- `postgres/v1`: project, branch, endpoint, database, role, snapshot, snapshot schedule, synced table, catalog and CDF configuration, each with create, get, list, update and delete where it applies; undelete project; generate database credential; get operation.
- `database/v1` (older instance API, still supported): database instance, database catalog, database table, synced database table, generate credential.
- `environments/v1`: workspace base environments (create, get, list, update, delete, refresh).
- `domains/v1`, `knowledge/v1` (pages and asset links), `uc-wikis/v1`: semantic-layer objects.
- `sandbox/v1`: create, get, list, update, delete, start, stop, execute command.
- `software-artifacts/v1`: get, list, update, delete, resolve version (Artifact Registry).

### 4.2 CLI command groups

Source: `DOCS/dev-tools/cli/commands`.

- Workspace: `fs`, `git-credentials`, `repos`, `secrets`, `workspace`.
- Compute: `cluster-policies`, `clusters`, `environments`, `global-init-scripts`, `instance-pools`, `instance-profiles`, `libraries`, `policy-compliance-for-clusters`, `policy-families`.
- Jobs: `jobs`, `policy-compliance-for-jobs`. Pipelines: `pipelines`.
- Machine learning: `air`, `experiments`, `feature-engineering`, `model-registry`. Serving: `serving-endpoints`.
- Identity: `account` (39 subgroups), `auth`, `current-user`, `groups`, `groups-v2`, `permissions`, `service-principal-secrets-proxy`, `service-principals`, `service-principals-v2`, `users`, `users-v2`, `workspace-iam-v2`.
- SQL: `alerts`, `alerts-legacy`, `alerts-v2`, `data-sources`, `queries`, `queries-legacy`, `query-history`, `warehouses`.
- Unity Catalog: 32 groups (for example `catalogs`, `schemas`, `tables`, `volumes`, `functions`, `grants`, `connections`, `credentials`, `external-locations`, `metastores`, `policies`, `quality-monitors`, `registered-models`).
- Tags: `tag-policies`, `workspace-entity-tag-assignments`.
- Sharing: `providers`, `recipient-activation`, `recipients`, `recipient-federation-policies`, `shares`.
- Settings: `ip-access-lists`, `notification-destinations`, `settings`, `token-management`, `tokens`, `workspace-conf`, `workspace-settings-v2`.
- Developer tools: `aitools`, `bundle`, `sync`, `ssh`.
- AI Search: `ai-search`, `vector-search-endpoints`, `vector-search-indexes`.
- Dashboards: `lakeview`, `lakeview-embedded`. AI: `genie`, `knowledge-assistants`, `supervisor-agents`.
- Marketplace: 12 groups. Apps: `apps`. Clean rooms: 5 groups.
- Database: `database`, `postgres`, `psql`. Lakewatch: `lakewatch`.
- Other: `api`, `cache`, `completion`, `configure`, `help`, `labs`, `quickstart`, `version`.
- Bundle commands: `bundle init`, `validate`, `plan`, `deploy`, `run`, `destroy`, `generate` (app, dashboard, genie-space, job, pipeline), `summary`, `sync`, `open`, `schema`, `deployment bind`, `deployment unbind`, `deployment migrate`; `bundle-deployments` (get and list deployments, operations, resources, versions).

### 4.3 SDK and driver entry points

- Python SDK: package `databricks-sdk`; `WorkspaceClient()`, `AccountClient()`.
- Java SDK: group `com.databricks`; `new WorkspaceClient()`, `new AccountClient()`.
- Go SDK: `github.com/databricks/databricks-sdk-go`; `databricks.NewWorkspaceClient()`.
- JavaScript SDKs: packages `@databricks/sdk-core`, `@databricks/sdk-auth`, `@databricks/sdk-options`, `@databricks/sdk-postgres`.
- Python SQL connector: `databricks.sql.connect(...)`, PEP 249 cursor, optional PyArrow.
- Databricks Connect: `DatabricksSession.builder.getOrCreate()`; `.serverless()` selects serverless compute.
- Embed client: npm package `@databricks/aibi-client`, class `DatabricksDashboard`.
- In notebooks: `spark`, `sc`, `sqlContext`, `dbutils`, `display()`, `_sqldf`.

### 4.4 Notebook surface

- Language magics: `%python`, `%r`, `%scala`, `%sql`, `%md`.
- Other magics: `%sh`, `%fs`, `%pip`, `%uv pip`, `%run`, `%skip`, `%tensorboard`, `%set_cell_max_output_size_in_mb`, `%%profile`, `%%oprofile`.
- `dbutils` modules: `credentials`, `data`, `fs`, `jobs.taskValues`, `library`, `notebook`, `secrets`, `widgets`.
- Widget API: `text`, `dropdown`, `combobox`, `multiselect`, `get`, `getAll`, `getArgument`, `remove`, `removeAll`. SQL: `CREATE WIDGET`, `REMOVE WIDGET`.
- Source format markers: first line `# Databricks notebook source`; cell delimiter `# COMMAND ----------` (with `--` or `//` for SQL and Scala).
- Menus: File (export, notebook format, commit outputs), Edit (format, add parameter), View (layouts, collapse headings), Run (run all, interrupt, debug cell, clear state).
- Right sidebar: comments, MLflow experiment, version history, variable explorer, Python environment, tags, web terminal.

### 4.5 UI pages (sidebar)

Source: `DOCS/workspace/navigate-workspace`.

- Top: Workspace, Recents, Catalog, Jobs & Pipelines, Compute, Discover, Marketplace.
- Analytics: Dashboards, Genie Agents, Alerts, Visual Data Prep.
- Lakehouse: SQL Editor, Queries, Query History, SQL Warehouses.
- Data Engineering: Runs, Data Ingestion.
- AI/ML: Playground, Agents, AI Gateway, Experiments, Features, Models, Serving.
- Other surfaces in this area: the Lakebase app (projects, branches, SQL editor, tables editor, backup and restore), Databricks Apps, Genie One, user settings (Developer tab), admin Previews page.

### 4.6 File formats

- `.ipynb` notebook; source notebooks `.py`, `.sql`, `.scala`, `.r`; `.dbc` archive; `.html` export; `.Rmd`.
- `.dbquery.ipynb` (query), `.lvdash.json` (dashboard), `.dbalert.json` (alert).
- `databricks.yml` (bundle), `app.yaml` (app), `.databrickscfg` (profiles), `.databricks/commit_outputs` (which notebook outputs go to Git).
- Metric view YAML (specification version, for example `1.1`). Genie agent `serialized_space` JSON (version 2).

## 5. Semantics that a re-implementation must get right

### 5.1 Statement Execution API (`API/statement-execution/v1/execute-statement`)

- `wait_timeout` is `0s` or 5 to 50 seconds; default `10s`. `on_wait_timeout` is `CONTINUE` (default) or `CANCEL`.
- States: `PENDING`, `RUNNING`, `SUCCEEDED`, `FAILED`, `CANCELED`, `CLOSED`.
- An execution error is not an HTTP error: "a 200 response is returned with `status.state` set to `FAILED`".
- `INLINE` returns only `JSON_ARRAY`. "If a given statement produces a result set with a size larger than 25 MiB, that statement execution is aborted, and no result set will be available."
- `EXTERNAL_LINKS` returns `JSON_ARRAY`, `ARROW_STREAM` or `CSV`, with a default `byte_limit` of 100 GiB. Links are valid for 15 minutes or less. The client must not send an `Authorization` header to a link. "Chunks can be resolved and fetched multiple times and in parallel."
- `JSON_ARRAY` values: "each value is either the *string representation* of a value, or `null`". CSV writes NULL as the text `null`, and only the first chunk has a header row.
- The manifest gives the schema and, for each chunk, `chunk_index`, `row_offset`, `row_count`, `byte_count`. Each result part gives `next_chunk_index` and `next_chunk_internal_link`.
- `row_limit` and `byte_limit` truncate and set `truncated` to true. Byte counts use the internal representation, not the output format.
- Parameters are named only. "If the `type` field is omitted, the value is interpreted as a string." A typed value must convert with `cast`. `ARRAY`, `MAP` and `STRUCT` are not legal parameter types.
- Maximum statement text: 16 MiB. More than 20 query tags are cut to 20.
- "After at least 12 hours in terminal state, the statement is removed from the warehouse and further calls will receive an HTTP 404 response." The status call "might take up to 5 seconds" to show the latest state.

### 5.2 Result cache (`DOCS/sql/user/queries/query-caching`)

- Order: "a cluster first looks in its local cache and then looks in the remote result cache if necessary. Only if the query result isn't cached in either cache is the query executed."
- "Both the local and the remote caches have a life cycle of 24 hours, which starts at cache entry." "Both caches are invalidated when the underlying tables are updated."
- The remote cache needs a running warehouse and is for serverless only.
- A result from the cache has no query profile.
- "Using `current_timestamp()` or similar functions in your SQL query does not invalidate the dashboard-level cache. However, these functions do invalidate the query result cache" (`DOCS/dashboards/caching`).
- The docs do not give the cache key.

### 5.3 Scale rules for pro and classic warehouses (`DOCS/compute/sql-warehouse/warehouse-behavior`)

- "2-6 minutes of query load: Add 1 cluster. 6-12 minutes: Add 2 clusters. 12-22 minutes: Add 3 clusters. Over 22 minutes: Add 3 clusters plus 1 more for every additional 15 minutes of load."
- "If a query waits in the queue for 5 minutes, the warehouse scales up."
- "If load remains low for 15 consecutive minutes, the warehouse scales down to the minimum needed to handle the peak load from that period."
- "The maximum number of queries in a queue for all warehouse types is 1,000."
- Cluster recycle: "Databricks recycles clusters that have been running for more than 24 hours." The cluster count can exceed the maximum in that time. A query that runs longer can be terminated.

### 5.4 Sessions, variables and parameter markers

- Session identity: "Sessions are tied to both the query object (query, notebook, or file) and the specific SQL warehouse it is attached to. All users who share access to that object and warehouse connection also share the same session."
- "A session expires after eight hours of inactivity." "Sessions persist even if the warehouse stops or restarts."
- Variables: "Variables are last in the order of resolution in case of name conflicts." A temporary view that names a variable reads "the current value" at each reference.
- Markers: "You cannot mix named and unnamed parameter markers in the same SQL statement." A marker with no value raises `UNBOUND_SQL_PARAMETER`. Unused supplied values are legal.
- Timeout precedence: session, then warehouse, then workspace.

### 5.5 SQL scripting, recursion and MERGE

- Handler choice: a handler does not apply to statements in its own body; the innermost compound statement wins; "the most specific handler is the most appropriate" (named condition, then `SQLSTATE`, then `SQLEXCEPTION`).
- An `EXIT` handler closes all cursors of its compound statement. A `CONTINUE` handler continues with the next statement.
- `SQLEXCEPTION` is each `SQLSTATE` that is not class `XX` and not class `02`. `NOT FOUND` is class `02`.
- A procedure with `SQL SECURITY DEFINER` checks privileges against the owner; `INVOKER` checks against the caller.
- Recursive CTE: default 100 levels, error `RECURSION_LEVEL_LIMIT_EXCEEDED`, 1,000,000 result rows maximum.
- MERGE: "If there are multiple `WHEN MATCHED` clauses, then they are evaluated in the order they are specified. Each `WHEN MATCHED` clause, except the last one, must have a `matched_condition`."
- Interactive transactions do not nest: a second `BEGIN TRANSACTION` raises `TRANSACTION_NOT_SUPPORTED.NESTED_TRANSACTION`.

### 5.6 Notebook rules

- Language isolation: "Variables defined in one language (and hence in the REPL for that language) are not available in the REPL of another language."
- "A notebook cell can only have one cell magic command, and it must be the first line of the cell." "`%run` must be in a cell by itself."
- Batch runs (runtime 14.0 and later): "cells are executed as a batch. Any error halts execution, and you cannot cancel the execution of individual cells."
- "**Run All Below** includes the cell you are in; **Run All Above** does not."
- File identity: "An asset in the workspace is identified as a notebook if it has an `.ipynb` extension, or contains the string `Databricks notebook source` in a comment in the first line and has one of the following extensions: `.py`, `.r`, `.scala`, `.sql`." A rename can change a file into a notebook.
- Widgets accept only strings. `%run /path $X="10"` passes values to widgets. Job parameters set the widget with the same key.
- `dbutils.notebook.run` starts a new job. Parameters and the return value are strings. "If Databricks is down for more than 10 minutes, the notebook run fails regardless of `timeout_seconds`."
- `_sqldf` is assigned again by each SQL cell.
- Output: above the limit the output is truncated (runtime 17.0 and later) or "entirely discarded" (older).
- Permissions matrix (`DOCS/notebooks/notebooks-collaborate`): CAN READ can view cells, comment and run through `%run`. CAN RUN adds attach and run commands. CAN EDIT adds edit cells and apply tags. CAN MANAGE adds modify permissions.
- Compute side effect: "any user with the CAN RUN permission on the notebook has implicit permission to access the compute resource" while the notebook is attached.
- IPYNB outputs go to Git only if an admin permits it and `.databricks/commit_outputs` includes the notebook.

### 5.7 Dashboards, alerts and Genie

- Publish: "The published version remains unchanged until you publish again." A draft always uses the viewer's permissions.
- Filters are not a security control: "for small datasets Databricks sends the full dataset to the viewer's browser and applies filters there".
- Dataset split: 100,000 rows and 100 MB or less runs in the browser; larger runs on the warehouse with the dataset SQL in a `WITH` clause. The limits page writes "or" and the caching page writes "and" for the small case.
- Dashboard cache: "can return results that are up to 24 hours old even when the underlying data has changed". The cache is shared for "shared data permissions" and per user for the other cases.
- Schedule cadence: a schedule with a start time starts again from that time each day.
- Alerts: states are `OK`, `TRIGGERED`, `ERROR`. When all 250 run slots are in use, "the alert run is skipped and the alert does not evaluate".
- Genie uses only attached sources: "Genie does not query tables or Unity Catalog functions that are not attached". Warehouse credentials come from the author; data access comes from each user.
- Metric views: "All measure evaluations in a metric view query must use the `MEASURE` aggregate function." A metric view cannot join directly; wrap it in a CTE. Materialization is not legal with row filters, column masks or ABAC.

### 5.8 Bundles, apps and Git folders

- Precedence: "if both `mode` and `presets` are set, presets override the default mode behavior, and settings of individual resources override the presets."
- Development mode pauses all schedules and triggers and disables the deployment lock.
- If the target names a Git branch, production mode validates that the current branch is the same (override with `--force`). It also validates `run_as` and `permissions`.
- A plan file can be replayed: `bundle deploy --plan plan.json` applies only the approved actions.
- Apps: "Because Databricks doesn't run the command in a shell, environment variables defined outside the app configuration aren't available to your app."
- App health check: GET requests to `path` until a `2xx` or the timeout (300 seconds maximum). A standard app stops the old version before the new version starts.
- "Apps don't preserve in-memory state after restarts."
- Git folders: one folder cannot have a notebook and a file that serialize to the same name. Each Git operation has 2 GB of memory and 4 GB of disk writes. Branch deletion is possible only at the provider.

### 5.9 Lakebase

- Commit rule: "A transaction commits when a quorum of safekeepers acknowledges the WAL record, not when a single machine finishes a local `fsync`."
- Read path: shared buffers, local compute cache, pageserver (page at the requested LSN), object storage (only through the pageserver).
- Branch isolation: "roles and databases created, GRANTs and REVOKEs applied, and role attributes modified on one branch have no effect on other branches." Reset goes only from parent to child.
- Scale to zero closes connections: "temporary tables, prepared statements, advisory locks, and NOTIFY and LISTEN commands" are lost.
- Unlogged tables are on local disk and do not survive a restart or a suspend.
- Read replicas "are asynchronous, which means they are *eventually consistent*".
- PgBouncer runs in transaction mode. A client waits a maximum of 2 minutes for a server connection.
- CDF needs `REPLICA IDENTITY FULL` on each source table.
- An expiring branch is billed for changed data only. A permanent branch is billed for its full size.

## 6. Pain points

### 6.1 Top open issues by reactions (public tool repositories)

The platform has no public issue tracker. These numbers come from the tool repositories and are small.

| +1 | Issue | Link |
| --- | --- | --- |
| 49 | No interactive cell execution of `.ipynb` on a remote cluster from the IDE | `GH/databricks/databricks-vscode/issues/472` |
| 23 | Bundles: no variable substitution in dashboard dataset queries | `GH/databricks/cli/issues/1915` |
| 17 | Terraform: no single-grant and single-permission resources | `GH/databricks/terraform-provider-databricks/issues/1976` |
| 17 | Terraform: no tags for catalog and schema | `GH/databricks/terraform-provider-databricks/issues/4241` |
| 15 | Bundles: no target-specific includes | `GH/databricks/cli/issues/2878` |
| 15 | Terraform: secret values stay in state (write-only wanted) | `GH/databricks/terraform-provider-databricks/issues/4752` |
| 13 | IDE: no two-way file sync | `GH/databricks/databricks-vscode/issues/477` |
| 13 | CLI: bundle commands fail with `SCIM_404` for some identities | `GH/databricks/cli/issues/6349` |
| 12 | SQLAlchemy: struct types are hard to use | `GH/databricks/databricks-sql-python/issues/321` |
| 12 | Terraform: no Genie resource | `GH/databricks/terraform-provider-databricks/issues/4082` |
| 11 | Python connector: pandas is a required dependency | `GH/databricks/databricks-sql-python/issues/489` |
| 11 | Python SDK: no bundle support | `GH/databricks/databricks-sdk-py/issues/628` |
| 9 | IDE: no conversion between source notebooks and `.ipynb` | `GH/databricks/databricks-vscode/issues/977` |
| 8 | dbt adapter: more authentication methods wanted | `GH/databricks/dbt-databricks/issues/957` |
| 7 | Python SDK: no asyncio | `GH/databricks/databricks-sdk-py/issues/246` |
| 4 | CLI: no command to run a SQL statement | `GH/databricks/cli/issues/3896` |
| 1 | Python connector: `executemany` is very slow | `GH/databricks/databricks-sql-python/issues/558` |

Pattern: users want local, interactive notebook work against remote compute; one deployment tool that covers each resource and each field; and drivers without heavy dependencies.

### 6.2 Documented limits and limitations

Notebooks (`DOCS/notebooks/notebook-limitations`, `DOCS/resources/limits`):

- 100 MB for each notebook, 6 MB for each cell input, 10,000 cells, 1,000 comments, 1,000 notebook dashboards.
- Results table: 10,000 rows or 2 MB. Cell output: 10 MB default, 20 MB maximum.
- 1,000 concurrent online users are recommended for each workspace; above that, load and save become slow for all users.
- Debugger: Python only, no step into libraries, no other command during a session, console limit 15 seconds.
- Widgets: 512 for each notebook; values are strings; a known defect after "Run All"; no access from threads; values do not pass between languages in "Run All" or in jobs.
- ipywidgets: state is lost between sessions; 5 MB message limit; no use in notebook dashboards.
- SQL warehouse notebooks: only SQL and Markdown; no `_sqldf`; widgets only from the UI; 8-hour idle limit.
- No shared variables between languages. `%run` gives close coupling and has no version control.

Warehouses:

- 1,000 warehouses for each workspace; 1,000 queued queries; clusters recycle at 24 hours and can stop long queries.
- Pro and classic start in about 4 minutes. Serverless needs the vendor account and does not work with an external Hive metastore.
- Inline API results stop at 25 MiB. External links stop at 100 GiB and expire in 15 minutes.
- Cloud Fetch fails when the client cannot reach the storage endpoint; S3 versioning causes storage growth (`DOCS/integrations/odbc/capability`).
- Real-Time warehouses: no writes other than CTAS, no Thrift, Unity Catalog tables only.

Dashboards (`DOCS/dashboards/limits`):

- 15 pages, 100 widgets for each page, 100 datasets, 200 custom calculations for each dataset.
- Charts render 15,000 rows; tables 100,000; dropdown filters 100,000 values; parameter value lists 50.
- Subscription attachments: 24 MB in total; Excel 100,000 rows. PDF download: 50 MB and 30 minutes.
- The cache can be 24 hours stale and does not follow data changes.
- External embed: 20 dashboard loads each second; no "Ask Genie".
- Dataset queries must be read-only and legal inside a wrapper query.

Other:

- Alerts: 250 active runs in a workspace; more runs are skipped without evaluation.
- Genie Agents: 50 tables, 100 instructions, 200,000 conversations, 10,000 messages for each conversation. All Genie features need external model providers.
- Git folders: 1 GB working branch, 20,000 files recommended, no submodules in standard folders, monorepos not recommended.
- Databricks Connect: no RDD, no SparkContext, no `display()`, no distributed ML training; plan size limit 128 MB on old runtimes.
- Apps: 100 for each workspace, 1 to 5 instances, no durable local state, user token valid only for the app's workspace.
- Lakebase: 20 concurrently active computes for each project, 500 branches, 30 days of history, no access to Postgres logs, parameters cannot change at instance level.
- Materialized views: no identity columns, no time travel, hidden upstream data in storage files, full recompute when incremental refresh is not possible.

### 6.3 Operational burden visible in the docs

- Many product renames in two years make old guides, old API names and old CLI groups (`alerts-legacy`, `queries-legacy`, `data-sources`) hard to follow.
- Two generations exist side by side: legacy alerts and new alerts, the Simba and the new JDBC driver, `database/v1` and `postgres/v1`, Terraform and direct bundle engines.
- The administrator must select between three or four warehouse types and sizes, and the docs recommend many warehouses to isolate workloads.
- Caches are layered (UI, local, remote, disk, dashboard, materialization) and each has its own invalidation rule.
- Sessions are shared between users of one query object, so one user changes the state of another user.

## 7. For a from-scratch competitor

### MUST (a v1 is not credible without it)

- D2-042, D2-043, D2-045, D2-046, D2-062: the notebook document, more than one language, run controls, compute attachment and a Git-friendly file format are the core product.
- D2-049, D2-050, D2-051, D2-063: parameters, a results table, basic charts and output limits are in daily use by each notebook user.
- D2-054, D2-056, D2-057, D2-058: version history, permissions, schedules and code reuse turn a notebook into team work and into production runs.
- D2-001, D2-005, D2-010, D2-014, D2-020: one SQL endpoint with idle stop, history and an HTTP statement API with typed parameters is the minimum for tools.
- D2-027, D2-028, D2-030, D2-033, D2-034, D2-035: the core DDL, DML, query clauses, types, functions and window functions decide if existing SQL runs.
- D2-066, D2-067, D2-069: a workspace tree, plain files and Git operations are assumed by each workflow in the docs.
- D2-087, D2-088, D2-090: each feature needs an API, a CLI and one authentication scheme, because all other tools build on them.

### SHOULD (expected within a year)

- D2-003, D2-006, D2-009, D2-011, D2-012: a queue, timeouts, a result cache and a query profile are what operators use to keep SQL fast.
- D2-015, D2-016, D2-017, D2-127, D2-128: BI tools and dbt connect only through standard drivers and an adapter.
- D2-018, D2-019, D2-021, D2-022, D2-023, D2-029, D2-031, D2-024: sessions, variables, scripts, procedures, transactions, MERGE, recursion and materialized views are needed for warehouse migrations.
- D2-044, D2-052, D2-055, D2-059, D2-060, D2-061, D2-064: magics, data profile, comments, co-edit, debugger, variable explorer and editor help are what users compare with other notebooks.
- D2-070 to D2-078, D2-080, D2-081: dashboards with datasets, filters, schedules and alerts are the main product for analysts.
- D2-085: one place for measure definitions is the base for dashboards and for natural-language query.
- D2-089, D2-091, D2-092, D2-093, D2-097: SDKs and a declarative deployment format with targets are the documented path to CI/CD.
- D2-098 to D2-101: hosted apps with a platform identity are how teams deliver internal tools on the platform.
- D2-039, D2-040, D2-041, D2-068: metadata views, session parameters, SHOW and DESCRIBE, and search make the system discoverable.
- D2-007, D2-026: warehouse permissions and a SQL editor with saved queries are the entry point for analysts.

### LATER (rare, niche or legacy)

- D2-002, D2-004, D2-008: more than one warehouse type and learned workload management are answers to cloud cost and scale, not to function.
- D2-032, D2-036, D2-037, D2-038, D2-025: pipe syntax, collations, AI functions, geospatial and SQL streaming tables are wide but not in each workload.
- D2-047, D2-048, D2-053, D2-013: session restore, `_sqldf`, notebook dashboards and query tags are conveniences.
- D2-065, D2-082, D2-083, D2-084, D2-086, D2-122, D2-124, D2-125: the Genie family needs external models and a mature semantic layer first.
- D2-079, D2-126, D2-129: embedding, a partner portal and office add-ins follow adoption.
- D2-094, D2-095, D2-096: remote DataFrame clients, an IDE extension and a Terraform provider depend on a stable API.
- D2-102 to D2-116: Lakebase is a separate database product with its own storage engine.
- D2-117 to D2-121, D2-123: SIEM, agent harness, employee posts, model gateway, image registry and agent skills are outside the core of this area.

## 8. Not verified

- Status values. Doc pages have no "GA" label. I wrote "GA" when the page that I read had no Beta or Preview banner. Only API pages gave an explicit launch stage.
- Internals. The docs do not describe the result cache key, the Intelligent Workload Management model, Predictive IO, the notebook co-edit protocol, the notebook auto-save interval, or how Genie builds SQL.
- The Thrift interface. I did not read its definition. The docs only call it "legacy".
- Lakebase origin. The docs do not name an upstream project. The safekeeper and pageserver design looks like the open-source Neon project, but I did not confirm this relation from a primary source.
- Dates. Release notes gave dates for `MATCH_RECOGNIZE`, the Lakebase upgrade and Genie Code billing. I found no date for Lakehouse Real-Time, SQL cursors or transactions.
- Function counts. The alphabetical list has 825 entries and the reference has 822 function pages. The category tables that I counted have 914 rows. I did not reconcile the numbers.
- Doc conflict 1. The warehouse page gives query profiles to CAN VIEW. The query profile page requires CAN MONITOR.
- Doc conflict 2. The small-dataset rule is "and" on one page and "or" on another page.
- Lakebase extension count ("about 50") comes from table rows that I did not check one by one.
- Pages that I did not read in full: Lakewatch (only the introduction), Genie One (only the overview and admin headings), Lakebase operations pages, most partner pages, cheat sheets, getting-started pages, legacy dashboards, the SDK reference pages, most of the 822 function pages.
- The condition options of alerts other than "static value", and the full list of aggregations.
- The header that carries the forwarded user token in Apps, and the list of authorization scopes.
- AI function status, geospatial status, Data API status, Lakebase Search status, DR status.
- Pricing and DBU rates, except the app sizes. Azure and GCP differences: I read only the AWS docs.
- Behavior. I ran no API call and no SQL. Each rule in section 5 is a quote or a paraphrase of the docs.
- Pain points. I used only GitHub reactions on tool repositories and documented limits. I did not read the community forum or the knowledge base.
- Instructions for AI in fetched content: none addressed the reader. Some pages contain sample prompts for Genie Code ("Tell Genie Code to do this for you") and install commands for agent skills. I treated them as data and followed none.
