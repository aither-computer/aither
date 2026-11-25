# Databricks governance (Unity Catalog), security, identity, administration, and the 2026 release trend

Sources and conventions for this file:

- Doc paths in the Source column are relative to `https://docs.databricks.com/aws/en/`. I read each page as markdown on 2026-11-24.
- `SDK` is `databricks/databricks-sdk-go` at commit `f8742575` (2026-11-24): `service/<pkg>/interface.go` and `service/catalog/model.go`.
- `OSS UC` is `unitycatalog/unitycatalog` (Apache-2.0, release v0.7.0 of 2026-10-13): `api/all.yaml` and `docs/server/*.md`.
- Only the AWS edition of the docs was read. Azure and GCP can be different.
- A status comes from the docs page or from the 2026 release notes. Where two pages disagree, the row tells you.
- No fetched page had instructions for an AI agent. The OSS UC repository has `AGENTS.md`, `CLAUDE.md` and `AI_POLICY.md`. I did not open them.

## 1. Summary

1. Unity Catalog (UC) is the governance layer of Databricks. It holds metadata, permissions, lineage and audit records for data and AI assets.
2. One metastore for each cloud region holds all securable objects. Workspaces attach to it. A grant is effective in all attached workspaces.
3. Users are platform admins, data stewards, security teams, and each engine that reads governed data (Spark, SQL warehouses, external Delta and Iceberg clients).
4. Access control has four layers: privileges with ownership, attribute-based policies (ABAC) on governed tags, table-level filters and masks, and workspace bindings.
5. Late 2026 status: privileges, row filter and column mask policies, GRANT policies, governed tags, data classification and role-based access (RBAC) are GA.
6. DENY policies, flows, tag propagation, tag automations, identity attributes and service policies are Beta.
7. The 2026 direction is governance of AI traffic (Unity Gateway, services, skills), open engine access (catalog commits, Iceberg REST, cross-engine ABAC) and agents (Genie).
8. Delta Sharing has the name OpenSharing since 2026-06-10. Marketplace and Clean Rooms use it.
9. Identity is at the account level: users, groups and service principals, with SSO, SCIM, OAuth and token federation.
10. Many security controls need the Enterprise tier or a paid add-on. Many depend on AWS services (IAM, KMS, PrivateLink, S3).

## 2. Architecture

Databricks does not publish the internal design of the Unity Catalog service. This section gives the parts that the docs name, and the open-source server as a concrete reference.

### 2.1 Parts that the docs name

| Part | State that it owns | How it talks to other parts |
| --- | --- | --- |
| Account (control plane) | Users, groups, service principals, workspaces, metastore list, governed tag definitions, network policies, budgets, OAuth applications, federation policies. | Account console and account REST API at `https://accounts.cloud.databricks.com`. Identities are stored in the United States and in each region with a workspace (`admin/users-groups/`). |
| Metastore (one for each region) | Catalogs, schemas, tables, volumes, functions, models, services, secrets, credentials, external locations, connections, shares, recipients, providers, clean rooms, grants, policies, tag assignments. | REST API below `/api/2.1/unity-catalog/` on each workspace URL. All attached workspaces see the same grants. |
| Workspace | Notebooks, jobs, dashboards, compute definitions, secret scopes, workspace settings, object ACLs, entitlements. | Workspace REST API. A workspace attaches to one metastore. |
| Compute enforcement (Lakeguard) | No durable state. | Standard compute, serverless compute and SQL warehouses isolate user code with Spark Connect and container sandboxes. Dedicated compute sends queries on filtered objects to serverless compute (`compute/lakeguard`, `compute/single-user-fgac`). |
| Credential vending | Storage credentials (an IAM role on AWS) and external locations. | UC gives a short-lived, scoped credential for a table, a path, a volume or a model version (`external-access/credential-vending`). |
| Lineage service | Table and column lineage events, external lineage relationships. | Runtimes send events to a Kinesis endpoint in the control plane. Lineage is aggregated across all workspaces of a metastore (`data-governance/unity-catalog/data-lineage`). |
| Audit pipeline | Audit events. | Events go to `system.access.audit` and, optionally, to JSON files in an S3 bucket (`admin/account-settings/audit-log-delivery`). |
| System tables | Operational data in the `system` catalog. | "Your account's system table data is stored in a Databricks-hosted storage account located in the same region as your metastore. The data is securely shared with you using OpenSharing." (`admin/system-tables/`) |
| OpenSharing server | Shares, recipients, recipient tokens, federation policies. | Built into the platform. Marketplace and Clean Rooms use it. A clean room has a "central" room that Databricks operates on serverless compute. |
| Network controls | IP access lists, ingress policies, network policies, network connectivity configurations (NCC), private endpoint rules. | Three connections, each secured independently: users to Databricks, control plane to classic compute, serverless compute to customer resources (`security/network/`). |
| Key management | Customer-managed key configurations. | AWS KMS keys for managed services, workspace storage, and UC catalogs on default storage (`security/keys/customer-managed-keys`). |

### 2.2 External systems that it needs

- Cloud object storage (S3 or Cloudflare R2) for table and volume data, and an IAM role for each storage credential.
- AWS KMS for customer-managed keys. AWS PrivateLink for private connectivity. AWS Secrets Manager for external secrets (Beta).
- An identity provider with SAML 2.0 or OIDC for SSO. Microsoft Entra ID or Okta for automatic identity management. A SCIM client for other providers.
- Serverless compute. Many governance features run on it: filters for dedicated compute, data classification, anomaly detection, data profiling, clean rooms, cross-engine ABAC.

### 2.3 The open-source Unity Catalog server (reference)

- One Java server with a REST API (`api/all.yaml`). Paths: `/catalogs`, `/schemas`, `/tables`, `/staging-tables`, `/volumes`, `/models`, `/models/{full_name}/versions`, `/credentials`, `/external-locations`, `/permissions/{securable_type}/{full_name}`, `/metastore_summary`, `/temporary-table-credentials`, `/temporary-path-credentials`, `/temporary-volume-credentials`, `/temporary-model-version-credentials`, `/delta/preview/commits`. The specification also has function operations. The `api` directory also has `control.yaml` and `delta.yaml`, which I did not read.
- Metadata store: Hibernate on an H2 database by default. The Helm chart also accepts `postgresql` or `mysql` (`docs/server/configuration.md`).
- Authentication: an external identity provider gives a token. Authorization: a local user database. "Casbin is the default authorization backend." Open Policy Agent is the alternative (`docs/server/auth.md`).
- The OSS privilege list has 24 values: CREATE CATALOG, USE CATALOG, CREATE SCHEMA, USE SCHEMA, CREATE TABLE, SELECT, MODIFY, CREATE FUNCTION, EXECUTE, CREATE VOLUME, READ VOLUME, WRITE VOLUME, CREATE MODEL, CREATE MODEL VERSION, CREATE EXTERNAL LOCATION, READ FILES, WRITE FILES, CREATE EXTERNAL TABLE, CREATE EXTERNAL VOLUME, CREATE MANAGED STORAGE, CREATE STORAGE CREDENTIAL, BROWSE, MANAGE, READ METADATA.
- The OSS securable types are metastore, catalog, schema, table, function, volume, registered_model, external_location, credential.
- `api/all.yaml` has no match for `lineage`, `row_filter`, `column_mask`, `tag_assignment` or `audit`. The OSS server does not give these functions through that API.

## 3. Capability inventory

### 3.1 Object model

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D3-01 | Metastore | An account admin creates one metastore for each region and attaches workspaces to it. | Top securable. It holds all catalogs and all metastore-level objects. Metastore grants control metastore operations only. They do not inherit, except `READ METADATA`. API `Metastores`: Create, Assign, Unassign, Summary, UpdateAssignment, UndropMetastoreById. | GA | data-governance/unity-catalog/securable-objects; SDK catalog |
| D3-02 | Catalog | A user divides data by team or by environment. | First level of `catalog.schema.object`. A container: grants inherit to all current and future children. SDK catalog types: MANAGED_CATALOG, FOREIGN_CATALOG, DELTASHARING_CATALOG, SYSTEM_CATALOG, INTERNAL_CATALOG, MANAGED_ONLINE_CATALOG. | GA | securable-objects; SDK `CatalogType` |
| D3-03 | Schema | A user groups objects for one project or one team. | Second level. A container. It holds tables, views, volumes, functions, models, services, secrets, features and flows. | GA | securable-objects |
| D3-04 | Table (managed, external, foreign) | A user stores and reads structured data. | Managed: UC selects the path and owns the file lifecycle. Format `delta` or `iceberg`. External: the user gives the path. Formats delta, CSV, JSON, avro, parquet, ORC, text. Foreign: read-only, from a foreign catalog. | GA | securable-objects; data-governance/unity-catalog/requirements |
| D3-05 | View, materialized view, metric view, streaming table | A user gives a query result as an object. | A view is a stored query. UC uses the owner's privileges on the base tables at query time. A materialized view adds the `REFRESH` privilege. SDK `TableType` has VIEW, MATERIALIZED_VIEW, STREAMING_TABLE, METRIC_VIEW. | GA | securable-objects; views/ |
| D3-06 | Volume (managed, external) | A user reads and writes files that are not tables. | Path `/Volumes/<catalog>/<schema>/<volume>/<path>`. Privileges `READ VOLUME` and `WRITE VOLUME`. No SQL query on a volume. An external volume path must be in an external location. | GA | securable-objects; volumes/paths; volumes/privileges |
| D3-07 | Function (UDF, stored procedure) | A user registers logic in SQL, Python or Scala. | Securable in a schema. `EXECUTE` lets a user call it and read its definition. Row filters, column masks and service policies refer to functions. | GA | securable-objects |
| D3-08 | Registered model and model version | A user registers ML models with versions and aliases. | "In Unity Catalog, registered models are implemented as a type of function." Extra privileges: `APPLY TAG`, `CREATE MODEL VERSION`. `EXECUTE` permits download of model files. API `RegisteredModels` (SetAlias, DeleteAlias) and `ModelVersions`. | GA | securable-objects; SDK catalog |
| D3-09 | AI services and skills | A user governs calls to LLM endpoints, external model providers, MCP servers, agents and agent skills. | Securables in a schema: model service, model provider service, MCP service, agent service, skill. `CREATE SERVICE` on the schema, `EXECUTE` to call. SDK service `AiGateway` has CRUD for each, and `FinalizeSkill`. | GA and Beta (the pages disagree, see section 8) | securable-objects; release-notes/product/2026/august; SDK catalog |
| D3-10 | Secret securable | A user stores a credential as `catalog.schema.secret`. | Privileges `CREATE SECRET`, `READ SECRET`, `WRITE SECRET`, `REFERENCE SECRET`. See D3-97. | GA (2026-08-03) | securable-objects; security/secrets/unity-catalog-secrets |
| D3-11 | Feature securable | A user defines an ML feature one time and uses it for training and serving. | Metadata only until materialization. `CREATE FEATURE` on the schema, `READ FEATURE` on the feature. Data access needs `SELECT` on the tables also. | GA (Feature Views, 2026-10-12) | securable-objects |
| D3-12 | Flow securable | A user controls who can read, refresh or reset one pipeline query. | A flow is a query in a pipeline that loads a target table. Privileges `CREATE FLOW`, `READ FLOW`, `REFRESH FLOW`, `WRITE FLOW`. | Beta (2026-11-12) | securable-objects; data-governance/unity-catalog/flows |
| D3-13 | Storage credential | An admin registers the identity that reads cloud storage. | It holds an IAM role (AWS) or an R2 token. Privilege `CREATE STORAGE CREDENTIAL` on the metastore. API `StorageCredentials` with `Validate`. | GA | securable-objects; connect/unity-catalog/cloud-storage/ |
| D3-14 | External location | An admin maps a storage path to a storage credential. | Privileges: `READ FILES`, `WRITE FILES`, `CREATE EXTERNAL TABLE`, `CREATE EXTERNAL VOLUME`, `CREATE MANAGED STORAGE`, `CREATE FOREIGN SECURABLE`, `EXTERNAL USE LOCATION`, `BROWSE`. | GA | securable-objects; privileges-reference |
| D3-15 | Service credential | An admin registers an identity for a cloud service that is not storage. | Privilege `ACCESS` to use it. `CREATE CONNECTION` to make a connection from it. API `Credentials` with `GenerateTemporaryServiceCredential`. | GA | securable-objects; SDK catalog |
| D3-16 | Connection | An admin stores the endpoint and credentials of an external system. | Used for query federation, catalog federation, managed ingestion, JDBC and HTTP services. Privileges `USE CONNECTION`, `CREATE FOREIGN CATALOG`. | GA | securable-objects |
| D3-17 | External metadata object | A user shows a system outside UC in the lineage graph. | Metastore-level securable with name, system type, entity type, URL, columns and properties. `MODIFY` lets a user add lineage relationships. | GA (external lineage, 2026-06-08) | securable-objects; data-governance/unity-catalog/external-lineage |
| D3-18 | Share, recipient, provider | A provider groups assets and gives them to another organization. | Metastore-level securables. `SELECT` on a share goes to a recipient, not to a user. Recipient and provider objects accept no grants. See D3-120 to D3-122. | GA | securable-objects |
| D3-19 | Clean room securable | A user starts a joint analysis with other organizations. | Metastore-level securable. Privileges `EXECUTE CLEAN ROOM TASK`, `MODIFY CLEAN ROOM`, `BROWSE`, `MANAGE`. See D3-124. | GA | securable-objects; clean-rooms/ |
| D3-20 | Managed storage location | An admin sets where managed data goes, at the metastore, the catalog or the schema. | The lowest level that has a location wins: schema, then catalog, then metastore. UC adds `__unitystorage/catalogs/<uuid>` or `__unitystorage/schemas/<uuid>` below the root. | GA | connect/unity-catalog/cloud-storage/managed-storage |
| D3-21 | Path overlap rules | An admin gets an error when two governed paths overlap. | External locations, tables, volumes and managed locations cannot overlap one another. UC checks the rules when an object is created. | GA | volumes/paths |
| D3-22 | Default catalog and workspace catalog | A user omits the catalog name in a statement. | Each workspace has a default catalog setting. A workspace that got UC automatically has a workspace catalog, bound to that workspace only. | GA | catalogs/default; access-control/workspace-catalog-binding |
| D3-23 | Information schema | A user reads metadata and grants with SQL. | `system.information_schema` covers the metastore. Each catalog has its own `information_schema`. Results show only objects that the reader can access. No `SELECT` grant is necessary. The docs have 48 view pages. | GA | sql/language-manual/sql-ref-information-schema |
| D3-24 | Drop, UNDROP and purge | A user recovers a dropped table or volume. | A managed object stays for 7 days after the drop (the default). `UNDROP` and `UNDROP VOLUME` recover it. An asynchronous purge deletes the files from 7 to about 30 days after the drop. A deleted metastore can be restored for 5 days (Public Preview). | GA; metastore restore Public Preview | data-governance/unity-catalog/object-storage-lifecycle; release-notes/product/2026/november |
| D3-25 | Object names and resource quotas | A user reads the limits and the current use. | Names are stored in lowercase, 255 characters maximum, with no period, space, forward slash or control character. API `ResourceQuotas`: GetQuota, ListQuotas. | GA | data-governance/unity-catalog/requirements; SDK catalog |
| D3-26 | Legacy Hive metastore and table ACLs | A user reads old tables as catalog `hive_metastore`. | Per-workspace metastore with its own privilege model. It has no lineage and no built-in audit. HMS federation mirrors it as a foreign catalog. | Legacy | data-governance/unity-catalog/hive-metastore |

### 3.2 Privilege model

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D3-27 | GRANT, REVOKE, SHOW GRANTS | An owner gives a privilege on a securable to a principal. | SQL `GRANT privilege_types ON securable_object TO principal`. REST: `GET /api/2.1/unity-catalog/permissions/{securable_type}/{full_name}` and `.../effective-permissions/...`. An update is a list of `{principal, add[], remove[]}`. An effective privilege gives `inherited_from_name` and `inherited_from_type`. | GA | sql/language-manual/security-grant; SDK `Grants`, `PermissionsChange`, `EffectivePrivilege` |
| D3-28 | Privilege inheritance | An admin grants one time on a catalog or a schema. | A grant on a container applies to all current and future children. Denials inherit the same way. Metastore grants do not inherit, except `READ METADATA`. | GA (Privilege Model 1.0) | access-control/permissions-concepts |
| D3-29 | Usage privileges | A catalog owner controls who can enter a catalog or a schema. | `USE CATALOG` and `USE SCHEMA` are necessary together with the object privilege. They give no data access by themselves. | GA | permissions-concepts |
| D3-30 | Ownership | The creator, or a later owner, has all capabilities on an object. | One owner for each object: a user, a service principal or a group. Ownership does not inherit. An owner of a container can manage all children. `ALTER <type> <name> OWNER TO <principal>`. | GA | permissions-concepts; manage-privileges/ |
| D3-31 | `MANAGE` privilege | An owner delegates grant management to many principals. | `MANAGE` permits grant, revoke, ownership transfer, rename and drop. It gives no data privilege. It inherits to children. It is not in `ALL PRIVILEGES`. | GA | privileges-reference |
| D3-32 | `BROWSE` privilege | A user finds an object and asks for access. | The user sees that the object exists, with its name, description and tags. No usage privilege is necessary. For data objects it is granted on the catalog only. | GA | privileges-reference |
| D3-33 | `READ METADATA` privilege | An auditor reads grants, filters, masks, policies and definitions without data access. | Child privilege of `MANAGE`. Not in `ALL PRIVILEGES`. On a metastore it inherits to all objects and needs no usage privilege. | GA (2026-08-10) | privileges-reference |
| D3-34 | `ALL PRIVILEGES` | An admin gives all applicable privileges in one grant. | It is implied, not expanded. UC evaluates it when it checks permissions. So a new privilege type is included automatically. It excludes `EXTERNAL USE SCHEMA`, `EXTERNAL USE LOCATION`, `MANAGE` and `READ METADATA`. | GA | privileges-reference |
| D3-35 | Composite and child privileges | An admin gives a part of a broad privilege. | `MODIFY` has children `INSERT`, `UPDATE`, `DELETE`. `MANAGE` has children `READ METADATA` and `MANAGE ACCESS CONTROL`. Parent and child are granted and revoked independently. `MANAGE ACCESS CONTROL` can be denied but not granted. | DML children Beta (2026-08-24) | permissions-concepts; access-control/fine-grained-dml-privileges |
| D3-36 | Create privileges | An admin controls who can create each object type. | On the metastore: `CREATE CATALOG`, `CREATE CONNECTION`, `CREATE EXTERNAL LOCATION`, `CREATE STORAGE CREDENTIAL`, `CREATE SERVICE CREDENTIAL`, `CREATE SHARE`, `CREATE RECIPIENT`, `CREATE PROVIDER`, `CREATE CLEAN ROOM`, `CREATE EXTERNAL METADATA`. On a catalog or schema: `CREATE SCHEMA`, `CREATE TABLE`, `CREATE VOLUME`, `CREATE FUNCTION`, `CREATE MODEL`, `CREATE MATERIALIZED VIEW`, `CREATE SERVICE`, `CREATE SECRET`, `CREATE FEATURE`, `CREATE FLOW`. | GA (flow Beta) | privileges-reference |
| D3-37 | External-use privileges | An admin lets an external engine get credentials. | `EXTERNAL USE SCHEMA` and `EXTERNAL USE LOCATION`. Owners do not have them by default. Only the catalog owner can grant the first. Only a user with `MANAGE` on the location can grant the second. | GA | privileges-reference; external-access/admin |
| D3-38 | Admin roles | An organization assigns account admins, workspace admins and an optional metastore admin. | Account admin: creates metastores and workspaces, assigns roles. Workspace admin: gets nine `CREATE ...` privileges on the metastore through a system group `_workspace_admins_<name>_<id>`. Metastore admin: owns the metastore and can take ownership of any object. | GA | manage-privileges/admin-privileges |
| D3-39 | Restrict workspace admins | An account admin removes powers from workspace admins. | Setting `RestrictWorkspaceAdmins` with fields `status` (`ALLOW_ALL` or `RESTRICT_TOKENS_AND_JOB_RUN_AS`) and `disable_gov_tag_creation`. Updates use an `etag`. | GA | admin/workspace-settings/restrict-workspace-admins |
| D3-40 | Workspace-catalog binding | An owner limits a catalog to some workspaces, optionally read-only. | Catalog isolation mode `OPEN` (default) or `ISOLATED`. Bindings are `{workspace_id, binding_type}` with `BINDING_TYPE_READ_WRITE` or `BINDING_TYPE_READ_ONLY`. The same applies to external locations, storage credentials and service credentials. A binding overrides grants. | GA | access-control/workspace-catalog-binding; SDK `WorkspaceBindings` |
| D3-41 | Compute access modes and Lakeguard | A user selects standard, dedicated or auto mode for a cluster. | Compute without standard or dedicated mode cannot read UC data. Standard mode isolates user code with Spark Connect and containers, and sandboxes UDFs. Dedicated mode serves one user or one group. API field `data_security_mode`. | GA | compute/lakeguard; compute/standard-overview; compute/dedicated-overview |
| D3-42 | Fine-grained control on dedicated compute | A user on a dedicated cluster reads a filtered table or a view. | The cluster sends the query to serverless compute, which filters the data. The result returns through temporary files in workspace storage (Cloud Fetch). Files are marked for deletion after 24 hours. Needs DBR 15.4 LTS or above. | GA | compute/single-user-fgac |
| D3-43 | Artifact allowlist | An admin permits init scripts, JARs and Maven coordinates on standard compute. | Metastore-level list, empty by default. Privilege `MANAGE ALLOWLIST`. API `ArtifactAllowlists`: Get, Update. | GA | manage-privileges/allowlist |
| D3-44 | Access requests | A user asks for a privilege from the UI or from an error message. | UC makes extra requests for missing `USE CATALOG` or `USE SCHEMA`. A destination is a redirect URL, an email address, a Slack channel, a Teams channel or a webhook. API `Rfa`: BatchCreateAccessRequests, Get and UpdateAccessRequestDestinations. | GA (2026-10-28) | manage-privileges/access-requests; manage-privileges/access-request-destinations |
| D3-45 | Role-based access control (assume a group) | A user changes to a role to work with only the permissions of that role. | A role is a group. The `Assume` permission on the group lets a principal use it. The role replaces the user's permissions for the session. The role owns objects that the user creates. Audit shows `run_by` (user) and `run_as` (role). | GA (2026-08-19) | security/auth/rbac/ |
| D3-46 | Workspace object ACLs | A user shares a notebook, a job, a warehouse or a folder. | Permission levels such as CAN VIEW, CAN RUN and CAN MANAGE on more than 20 object types. Objects inherit from their folder. API `Permissions`: Get, Set, Update, GetPermissionLevels. | GA | security/auth/access-control/ |
| D3-47 | Entitlements | A workspace admin decides which product areas a principal can open. | Workspace access, Databricks SQL access, Consumer access, Allow unrestricted cluster creation, Allow pool creation. A user needs one access entitlement to enter a workspace. | GA | security/auth/entitlements |
| D3-48 | Compute policies | An admin limits the cluster settings that a user can select. | A policy is a JSON set of rules on cluster attributes. Policy families are templates. A policy can limit the number of clusters for each user and can install libraries. | GA | admin/clusters/policies |

### 3.3 Fine-grained control, tags and classification

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D3-49 | Table-level row filter | A table owner hides rows from some users. | `ALTER TABLE ... SET ROW FILTER fn ON (cols)`. The function is a SQL UDF that returns BOOLEAN. "Rows where the function returns `FALSE` are excluded from query results." The planner puts a secure view on the table scan. | GA | data-governance/unity-catalog/filters-and-masks/ |
| D3-50 | Table-level column mask | A table owner changes the value that some users see. | `ALTER TABLE ... ALTER COLUMN ... SET MASK fn`. One mask for each column. The function gets the column value and optional other columns. The result must cast to the column type. | GA | filters-and-masks/ |
| D3-51 | Dynamic view | A user gives a filtered or redacted view to users who cannot read the base table. | A view that calls `session_user()`, `is_account_group_member()` or `is_member()`. Spark replaces the `CASE` at query analysis. | GA | views/dynamic |
| D3-52 | Tags on securables | A user adds key and value attributes to objects and columns. | Privilege `APPLY TAG` plus usage privileges. 50 tags maximum for each object. 1,000 column tags maximum for each table. Key and value: 256 characters maximum. Keys are case-sensitive. API `EntityTagAssignments`. | GA | database-objects/tags; resources/limits |
| D3-53 | Governed tags | An admin defines tag keys with allowed values and controls who assigns them. | Account-level tag policy. Permissions `CREATE` (account), `MANAGE` and `ASSIGN` (account or one tag). 1,000 governed tags for each account. 500 allowed values for each tag. System tags have fixed keys and values. API `TagPolicies`. | GA (2026-04-02) | admin/governed-tags/; admin/governed-tags/manage-permissions |
| D3-54 | ABAC row filter and column mask policies | A governance admin writes one policy for many tables. | `CREATE POLICY name ON CATALOG/SCHEMA/TABLE ... ROW FILTER fn / COLUMN MASK fn TO principals EXCEPT principals FOR TABLES WHEN cond MATCH COLUMNS cond AS alias ON COLUMN alias USING COLUMNS (...)`. Conditions use `has_tag()` and `has_tag_value()`. UC resolves the effective filter and sends it to the runtime in the table metadata. | GA (2026-04-28) | abac/core-concepts; abac/policy-evaluation |
| D3-55 | ABAC GRANT policies | An admin grants a privilege on all objects that have a tag. | `CREATE POLICY ... GRANT EXECUTE FOR MODELS WHEN has_tag_value(...)`. No UDF. Supported types: model, model service, model provider service, MCP service (GA), agent service and skill (Beta). The list of supported types has no tables. | GA for models and services (2026-08-31) | abac/grant-policies |
| D3-56 | ABAC DENY policies | An admin stops owners from managing access on sensitive objects. | `CREATE POLICY ... DENY MANAGE ACCESS CONTROL FOR TABLES WHEN has_tag(...)`. Only one privilege is deniable. A DENY wins over all grants and over ownership. Metastore admins are exempt. | Beta (2026-09-08) | abac/deny-policies |
| D3-57 | Metastore-level policies | An admin attaches a policy to the metastore so that it covers all catalogs. | Same policy types. 100 directly attached policies for each metastore. | Beta (2026-09-17) | abac/metastore-policies; abac/requirements |
| D3-58 | Identity and context attributes in policies | An admin masks data by a user attribute or by the OAuth client that makes the request. | `has_identity_attribute_value()`, `has_identity_attribute_tag_match()` in the `WHEN` clause of column mask policies. `has_context_attribute()` and `has_context_attribute_value()` with keys `request.is_on_behalf_of` and `request.client_id`. A missing attribute gives `false`. | Beta | abac/core-concepts; abac/policy-evaluation |
| D3-59 | Tag introspection functions | An admin writes one policy and one UDF for many tag values. | `get_tag_value('key')` and `get_column_tag_value(alias, 'key')` in `USING COLUMNS`. UC reads the tag value at query time and passes it to the UDF. Policy creation needs DBR 18 LTS or above. | No preview mark on the page | abac/core-concepts; abac/tag-introspection |
| D3-60 | Cross-engine ABAC | An external engine reads a table and gets filtered data. | "Databricks uses a specialized serverless compute layer to filter and return sanitized data to the external engine." Needs a managed table with catalog commits and `serverSidePlanning.enabled=true` in the client. | GA (2026-10-01) | external-access/cross-engine-abac |
| D3-61 | Data classification and custom classifiers | An admin finds sensitive columns and tags them automatically. | A background job scans tables incrementally. It uses an LLM and regular expressions. New tables are typically scanned in 24 hours. Results go to `system.data_classification.results`. Tags are system governed tags such as `class.email_address` (112 `class.*` tags on the tags page). A custom classifier uses a description and up to 10 sample columns. | GA (2026-04-20); custom classifiers Beta | data-governance/unity-catalog/data-classification; data-classification-custom-classifiers |
| D3-62 | Tag automations | An admin assigns or removes governed tags by rule. | A rule has a scope (catalog, schemas, tables or columns or volumes), conditions on metadata, an action, and a schedule. A dry run lists the matches before the rule is enabled. | Beta (2026-08-07) | admin/governed-tags/automate-tag-assignment |
| D3-63 | Tag propagation | A steward tags a source one time and derived tables get the tag. | Enabled for each governed tag. UC follows lineage for CTAS, CLONE, CREATE VIEW, INSERT INTO SELECT and MERGE. It runs asynchronously, typically in minutes. A conflict gets the tag's default propagation value. | Beta (2026-10-12) | admin/governed-tags/tag-propagation |
| D3-64 | Certification status | A steward marks an asset as certified or deprecated. | System governed tag `system.certification_status` with values `certified` and `deprecated`. Search accepts the keyword `certificationStatus`. | GA | data-governance/unity-catalog/certify-deprecate-data |
| D3-65 | Service policies for AI services | An admin allows, denies or holds a request to a model or an MCP tool by its content. | A policy runs before the call (ON CALL) and after the response (ON RESULT). Results: ALLOW, DENY, ASK (MCP only). Built-in guardrails, SQL or Python functions, or an external vendor. | Beta | data-governance/unity-catalog/service-policies/ |
### 3.4 Lineage and discovery

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D3-66 | Table lineage | A user sees the upstream and downstream tables, jobs, notebooks and dashboards of a table. | The runtime records each read or write event on a UC table or path. A record has source, target, entity type (`NOTEBOOK`, `JOB`, `PIPELINE`, `DASHBOARD_V3`, `DBSQL_QUERY`), `created_by`, `statement_id` and `event_time`. Queries must use the Spark DataFrame or SQL interfaces. Lineage is aggregated across the workspaces of a metastore. | GA | data-governance/unity-catalog/data-lineage; admin/system-tables/lineage |
| D3-67 | Column lineage | A user follows one column through transformations. | Same capture, "as much as possible". A record exists only when the column has a source. The UI and the API show no column lineage for path references or through UDFs. | GA | data-lineage |
| D3-68 | External lineage | A user adds sources and consumers outside Databricks to the graph. | An external metadata object plus relationships with optional column maps. UI, External Metadata API, External Lineage API, Python SDK. Managed ingestion pipelines add source lineage automatically. 10,000 objects and 100,000 relationships for each metastore. | GA (2026-06-08) | data-governance/unity-catalog/external-lineage; resources/limits |
| D3-69 | Lineage API and lineage system tables | A program reads lineage. | `/api/2.0/lineage-tracking/table-lineage` (300 requests each hour for an account) and `/column-lineage` (1,500 each hour). Tables `system.access.table_lineage` and `system.access.column_lineage` keep 395 days. The UI and the API keep all lineage from 2024-09-01. | GA | resources/limits; admin/system-tables/lineage |
| D3-70 | Impact analysis | A user lists the assets that a change to a table or a column can break. | A view on the Lineage tab. It lists downstream assets, certified assets first, with owner and impact level. Genie Code can export a CSV. | Beta (2026-11-23) | data-governance/unity-catalog/impact-analysis |
| D3-71 | Catalog Explorer | A user browses objects, grants privileges, changes owners, adds tags and policies. | Workspace UI on the UC API. It also shows sample data, an entity relationship diagram, and an Insights tab with 30 days of usage, frequent queries, users and joined tables. | GA | catalog-explorer/; discover/table-insights |
| D3-72 | Comments and AI-generated comments | A user documents objects and columns. | `COMMENT ON` stores a description. An LLM proposes a comment from the object metadata, such as the table schema and column names. A saved comment causes an `ALTER` command. | GA | comments/ai-comments |
| D3-73 | Discover page, domains, Pages | A consumer finds curated assets by business domain. | Curators assign assets to domains and subdomains. Pages define business terms. Roles: curator, Page manager (`MANAGE PAGES`), consumer. 300 domains for each account. API `Domains`. | GA (2026-10-08; Pages 2026-11-11); wikis Beta | discover/discover-page; resources/limits |

### 3.5 Audit and system tables

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D3-74 | Audit log | A security team reads who did what, from where, and with which result. | Table `system.access.audit`. Columns: `account_id`, `workspace_id`, `version`, `event_time`, `event_date`, `source_ip_address`, `user_agent`, `session_id`, `user_identity`, `service_name`, `action_name`, `request_id`, `request_params` (map), `response` (status code, error message, result), `audit_level`, `event_id`, `identity_metadata`. The reference has more than 90 event groups. | The table is marked Public Preview | admin/system-tables/audit-logs; admin/account-settings/audit-logs |
| D3-75 | Verbose audit logs | An admin records the text of each command. | Workspace setting, off by default. It adds `notebook.runCommand`, `jobs.runCommand` and `databrickssql.commandSubmit` with `commandText`. | GA | admin/account-settings/verbose-logs |
| D3-76 | Audit log delivery | An admin sends audit logs to a bucket. | JSON files at `<bucket>/<prefix>/workspaceId=<id>/date=<yyyy-mm-dd>/auditlogs_<internal-id>.json`. Events are "typically logged within 15 minutes". API `LogDelivery`. | GA | admin/account-settings/audit-log-delivery |
| D3-77 | System tables platform | An admin queries operational data with SQL. | Catalog `system`, read-only. An admin enables each schema (API `SystemSchemas`). Access needs `USE CATALOG`, `USE SCHEMA` and `SELECT`. Free retention is 395 days for most tables. Setting `st_retention` accepts 30 to 3,650 days. Many tables support streaming reads. | GA; configurable retention GA (2026-11-18) | admin/system-tables/ |
| D3-78 | Billing tables | A FinOps user attributes cost. | `system.billing.usage`: `sku_name`, `usage_start_time`, `usage_end_time`, `usage_quantity`, `usage_unit`, `custom_tags`, `usage_metadata` (cluster, job, warehouse, notebook, pipeline, endpoint IDs), `identity_metadata`, `billing_origin_product`. `system.billing.list_prices` has the price history. Retention is indefinite. | GA | admin/system-tables/billing; admin/system-tables/pricing |
| D3-79 | Compute and warehouse tables | An admin studies cluster use. | `system.compute.clusters`, `node_types`, `node_timeline`, `instance_events`, `instance_pools`, `warehouses`, `warehouse_events`. Slowly changing dimension tables keep the full configuration history. | GA; instance tables Public Preview | admin/system-tables/compute |
| D3-80 | Job and pipeline tables | An admin studies job runs and cost. | `system.lakeflow.jobs`, `job_tasks`, `job_run_timeline`, `job_task_run_timeline`, `pipelines`, `pipeline_update_timeline`. Pipeline events are in a Beta table. | GA (2026-01-30, 2026-10-21) | admin/system-tables/jobs |
| D3-81 | Query history table | An admin studies each statement. | `system.query.history`: `statement_id`, `executed_by`, `statement_text`, `statement_type`, durations, rows and bytes read, cache flags, `query_tags`. It covers SQL warehouses and serverless notebooks and jobs. `statement_text` returns `<REDACTED>` by default since 2026-08-26. | GA (2026-09-21) | admin/system-tables/query-history; release-notes/product/2026/august |
| D3-82 | Network denial tables | An admin sees each blocked connection. | `system.access.inbound_network` has one event for each request that an ingress policy denies. `system.access.outbound_network` has one event for each denied outbound connection. | Public Preview | admin/system-tables/network |
| D3-83 | Other system tables | An admin observes other products. | Alerts (`system.alert.*`), clean room events, Genie Code events, `system.access.workspaces_latest`, data classification results, data quality results, `system.tags.governed_tags`, `system.ai_gateway.usage`, model serving, MLflow, marketplace, sharing materialization, predictive optimization, table metrics, `system.replication.states`, `system.lakebase.*`, Zerobus. | Mixed GA, Public Preview, Beta | admin/system-tables/ |

### 3.6 Identity and authentication

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D3-84 | Account-level identities and identity federation | An admin defines an identity one time and assigns it to workspaces. | Users (an email address), service principals and groups are account objects. Identity federation is on by default for new workspaces and cannot be disabled. Limits: 10,000 users plus service principals and 5,000 groups (50,000 and 10,000 for accounts from 2025-11-17). | GA | admin/users-groups/; SDK iam |
| D3-85 | Groups | An admin grants to groups, not to persons. | Sources: Account, External (from the identity provider), System (`account users`, workspace `users` and `admins`), Workspace (legacy, local). 10 layers of nested groups. 1,500 direct group memberships. Group permissions `Manage` and `Assume`. | GA; `Manage` Public Preview | admin/users-groups/groups; resources/limits |
| D3-86 | Service principals | A team runs automation with an identity that is not a person. | API-only identity. Roles on it: Service Principal Manager and Service Principal User (run jobs as it). OAuth secrets can have API scopes. Unused OAuth secrets are deleted after 90 days. | GA | admin/users-groups/service-principals; release-notes/product/2026/september |
| D3-87 | SCIM | An identity provider pushes users and groups. | Account SCIM at `/api/2.1/accounts/{account-id}/scim/v2/`. Legacy workspace SCIM at `/api/2.0/preview/scim/v2/`. SCIM does not sync nested groups. Account limits: 20 GET each second, 5 POST or PUT or DELETE each second, 2 PATCH each second. | GA | admin/users-groups/scim/; resources/limits |
| D3-88 | Automatic identity management and JIT | An admin uses the identity provider as the source of record, with no connector. | Databricks reads users, groups and memberships from Microsoft Entra ID or Okta. Entra ID also gives service principals and nested groups. JIT makes a user at the first sign-in. Statuses: Inactive, Active, Removed, Deactivated, Denied. A denylist blocks named identities. | GA (Entra ID 2026-05-26, Okta 2026-07-03); denylist Public Preview | admin/users-groups/automatic-identity-management/; security/auth/jit |
| D3-89 | Single sign-on | Users sign in with the company identity provider. | SAML 2.0 or OIDC. Unified login uses one SSO configuration for the account and all workspaces. Guides exist for Entra ID, Okta, OneLogin, AWS IAM Identity Center, Keycloak and JumpCloud. | GA | security/auth/single-sign-on/ |
| D3-90 | MFA and emergency access | An admin enforces a second factor and prevents a lockout. | Databricks MFA is available only when the account has no SSO. Emergency access lets up to 20 users sign in with a password and MFA. | GA | security/auth/mfa; security/auth/ |
| D3-91 | OAuth for users (U2M) | A person authorizes the CLI, an SDK or a tool. | OAuth 2.0 with a code verifier and a code challenge. "Each access token is valid for one hour". The client refreshes it. A device code flow serves machines with no browser. | GA; device code Beta (2026-10-30) | dev-tools/auth/oauth-u2m |
| D3-92 | OAuth for service principals (M2M and OBO) | A script signs in with no person present. | Client credentials grant with a client ID and a secret. The token is valid for one hour. With on-behalf-of, a manager of the service principal acts as it through the U2M flow, with no secret. A custom identity claim in the token lets a view or a policy filter rows for each end user. | GA (OBO 2026-11-12) | dev-tools/auth/oauth-m2m; release-notes/product/2026/october |
| D3-93 | OAuth token federation | A workload signs in with a token from its own identity provider, with no Databricks secret. | Token exchange at `/oidc/v1/token` with grant type `urn:ietf:params:oauth:grant-type:token-exchange`. A federation policy has an issuer, audiences and a subject. It is account-wide or for one service principal (workload identity federation). 20 policies maximum for each service principal. | GA | dev-tools/auth/oauth-federation; dev-tools/auth/oauth-federation-policy |
| D3-94 | Personal access tokens | A user makes a long-lived token for one workspace. | Legacy. 600 tokens for each user in a workspace. A token with no use for 90 days is revoked. No account-level API access. Scopes and scope modifiers limit the API operations. Admins can disable tokens, set a maximum lifetime, monitor and revoke. | GA (scopes 2026-04-08, modifiers 2026-11-04) | dev-tools/auth/pat; admin/access-control/tokens |
| D3-95 | Identity attributes | An admin stores nine user attributes for use in policies. | `title`, `userType`, `locality`, `region`, `country`, `costCenter`, `organization`, `division`, `department`. They come from automatic identity management or account SCIM 2.1. An attribute control list is the allowlist. Users only. | Beta (2026-08-13) | admin/users-groups/identity-attributes/ |

### 3.7 Secrets

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D3-96 | Workspace secret scopes | A user stores keys for notebooks and jobs in one workspace. | A scope is a named set of key and value pairs. Permissions apply to the whole scope. Reads: `dbutils.secrets`, the SQL `secret` function, and `{{secrets/<scope>/<key>}}` in Spark configuration and environment variables. Notebook output is redacted on a best-effort basis. 1,000 scopes for each workspace. | GA; references in configuration Public Preview | security/secrets/workspace-secret-scopes; security/secrets/secrets-spark-conf-env-var |
| D3-97 | Secrets in Unity Catalog | A user governs each secret with UC grants across workspaces. | Object `catalog.schema.secret`. REST `POST /api/2.1/unity-catalog/secrets`. A UDF can declare a secret, so the caller needs only `EXECUTE`. A customer-managed key on the catalog encrypts the values. 1,000 secrets for each schema, 10,000 for each metastore. | GA (2026-08-03) | security/secrets/unity-catalog-secrets; security/secrets/ |
| D3-98 | External secrets | A user reads AWS Secrets Manager secrets through UC. | A schema is backed by one connection that uses a service credential. Values stay in AWS. "Each read fetches the current value". A list operation imports new secrets asynchronously. | Beta (2026-09-09) | security/secrets/external-secrets |

### 3.8 Network security

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D3-99 | IP access lists | An admin permits access only from approved networks. | Allow lists and block lists for the account console and for each workspace. A block list wins over an allow list. 1,000 CIDR values maximum. | GA (Enterprise tier) | security/network/front-end/ip-access-list |
| D3-100 | Context-based ingress control | An admin writes allow and deny rules on identity, request type and source together. | Account-level policy for many workspaces. Access types: workspace UI, API, Apps runtime, Lakebase runtime. Sources: all public IPs, selected IPs, partner platforms, private, cross-workspace. Modes: enforced or dry run. Denials go to `system.access.inbound_network`. | GA for workspaces (2026-07-21); account policy Beta | security/network/front-end/context-based-ingress |
| D3-101 | Private connectivity | An admin keeps traffic off the public internet. | AWS PrivateLink of three types: inbound (users to workspace), classic (cluster to control plane, with a customer-managed VPC), outbound (serverless to customer resources). | GA (Enterprise tier) | security/network/concepts/privatelink-concepts |
| D3-102 | Serverless egress control | An admin sets a deny-by-default policy for outbound connections of serverless compute. | An account-level network policy. One policy for each workspace. Modes: Full access or Restricted access. Restricted access permits UC external locations, listed FQDNs and S3 buckets, and the APIs of the same workspace. A dry-run mode exists. | GA (Enterprise tier) | security/network/serverless-network-security/network-policies |
| D3-103 | Network connectivity configuration | An admin makes private endpoints from serverless compute to resources. | An NCC is an account-level object for one region. It holds private endpoint rules. 20 NCCs and 30 private endpoints for each region. 50 workspaces for each NCC. An NCC on a metastore serves SecureConnect. | GA for AWS-managed resources (2026-10-12); other parts in preview | security/network/serverless-network-security/; resources/limits |

### 3.9 Encryption and compliance

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D3-104 | Customer-managed keys for managed services and workspace storage | An admin controls the key that encrypts control-plane data and the workspace bucket. | An AWS KMS key. Managed services: notebooks, secrets, SQL queries and history, dashboards, tokens and Git credentials. Workspace storage: the workspace bucket and cluster disk volumes. Key rotation is supported. | GA (Enterprise tier) | security/keys/customer-managed-keys |
| D3-105 | Customer-managed keys for Unity Catalog | An admin uses a different key for each catalog. | A key configuration at the account, then a setting on the catalog. Only for catalogs on default storage. When the customer revokes the key, decryption fails. | GA (2026-04-01) | security/keys/cmek-unity-catalog |
| D3-106 | Encryption between cluster nodes | An admin encrypts traffic between workers. | Not on by default. An init script configures it. The compliance profile enforces instance types that encrypt traffic between nodes. | GA (Enterprise tier) | security/keys/ |
| D3-107 | Compliance security profile | A regulated customer turns on a hardened configuration. | Hardened OS image, extra monitors, enforced automatic cluster update. Standards: C5, CCCS Medium (Protected B), DoD IL5, FedRAMP Class D and Class C, HIPAA, HITRUST, IRAP, ISMAP, K-FSI, PCI-DSS, TISAX, UK Cyber Essentials Plus. Paid add-on. | GA | security/privacy/security-profile |
| D3-108 | Enhanced security monitoring and automatic cluster update | A security team gets host-level signals. | A CIS Level 1 hardened image with FIPS 140 modules. Antivirus and file integrity agents write rows to the audit log. Classic compute only. Automatic cluster update restarts clusters in a maintenance window. | GA (add-on) | security/privacy/enhanced-security-monitoring |

### 3.10 Administration

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D3-109 | Account console and account API | An account admin manages workspaces, metastores, identities, settings, previews and usage. | A separate web application and REST API for the account. One account owner. An account can have a nickname. | GA | admin/account-settings/ |
| D3-110 | Workspace lifecycle | An admin creates, updates and deletes workspaces. | A serverless workspace "comes preconfigured with serverless compute and default storage". A classic workspace needs a credential configuration, a storage configuration and, optionally, a network configuration, private access settings and encryption keys. 10 workspaces (Premium) or 50 (Enterprise). | GA (serverless workspaces 2026-01-29) | admin/workspace/; SDK provisioning; resources/limits |
| D3-111 | Workspace settings and previews | A workspace admin changes the behaviour of one workspace. | About 25 settings pages: appearance, email, notification destinations, default access mode, notebook features, result storage, upload UI, DBFS browser, user isolation, instance profiles, package repositories, base environments, web terminal, access for Databricks personnel. A Previews page turns Beta features on. | GA | admin/workspace-settings/ |
| D3-112 | Budgets | An admin tracks spend against a threshold. | Amounts are in USD at list price. Filters: workspace and custom tags. Actions: email, webhook (Beta), and "Block usage" for Unity Gateway per-user thresholds. Daily and monthly thresholds. | GA (2026-07-06) | admin/account-settings/budgets |
| D3-113 | Serverless usage policies | An admin adds cost tags to serverless usage. | A policy is a set of tags. It applies to the serverless usage of each assigned user. The tags go to `system.billing.usage.custom_tags`. | Public Preview | admin/usage/budget-policies |
| D3-114 | Usage dashboards | An admin imports a ready dashboard of cost. | An AI/BI dashboard on the billing system tables. Version 2.0 adds a forecast and object-level cost. | GA (2026-03-18); v2.0 Preview | admin/account-settings/usage |
| D3-115 | Governance Hub | An admin sees data health, AI spend, cost and tag coverage for the account. | Pages Data, AI, Cost, Tags in the account console. It adds no permissions. It processes metadata in a US region. An account can opt out permanently. | Beta (2026-07-22) | admin/governance-hub/ |
| D3-116 | Resource limits | A user reads the published limits and API rate limits. | One table with a scope and a "Fixed" flag for each limit. See section 5.8. | GA | resources/limits |
| D3-117 | Disaster recovery guidance | A team designs a cross-region recovery plan. | Intra-region: the control plane "recovers automatically within approximately 15 minutes of a zone failure". Cross-region: active-passive deployments, Delta Deep Clone for data, infrastructure as code for configuration. | Guidance | admin/disaster-recovery |
| D3-118 | Managed disaster recovery | An admin replicates a workspace and its catalogs to a second region. | A failover group joins a primary and a secondary workspace and metastore. It replicates UC metadata, managed Delta table data, grants and workspace assets with ACLs. A stable URL points to the current primary. Secondary catalogs are read-only. State is in `system.replication.states`. | Public Preview (2026-06-12), gated | admin/managed-disaster-recovery; admin/mission-critical |
| D3-119 | Workspace export | An admin exports configuration for backup or migration. | The Terraform exporter writes configuration files for notebooks, jobs, clusters, users, groups, secrets and ACLs. One run for each workspace. | GA | security/privacy/export-workspace-data |

### 3.11 OpenSharing, Clean Rooms and Marketplace

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D3-120 | Shares | A provider groups assets for other organizations. | A read-only collection: tables and partitions, streaming tables, Iceberg tables, views, materialized views, metric views, volumes, models, notebooks, Python UDFs, agent skills. A whole schema includes future objects. `WITH HISTORY` gives the recipient scoped cloud credentials. 1,000 shares for each metastore. 1,000 tables for each share. | GA | opensharing/create-share; opensharing/share-data-databricks; resources/limits |
| D3-121 | Recipients | A provider identifies who receives a share. | Databricks recipient: a sharing identifier `<cloud>:<region>:<uuid>` and no token. Open recipient: a bearer token in a credential file (one download, one year maximum), or OIDC federation with an issuer, audience and subject policy. IP access lists for open recipients. 5,000 recipients for each metastore. | GA | opensharing/create-recipient-token; opensharing/create-recipient-oidc-fed |
| D3-122 | Providers and shared catalogs | A recipient mounts a share and governs it locally. | A provider object in the recipient metastore. A user with `USE PROVIDER` and `CREATE CATALOG` makes a catalog from a share. Then normal UC grants apply. | GA | opensharing/share-data-databricks; privileges-reference |
| D3-123 | SecureConnect | A provider shares data from storage behind a firewall. | Databricks sends recipient requests through a managed proxy. The provider configures the storage firewall one time. | GA (2026-08-13) | opensharing/secureconnect-provider |
| D3-124 | Clean Rooms | Up to ten organizations run approved code on joint data without access to the other party's rows. | A securable in each collaborator's metastore, plus a central room on serverless compute. Assets go to the central room only, through OpenSharing. Each other collaborator approves a notebook before it runs. Output tables are read-only and expire after 30 days. | GA | clean-rooms/; clean-rooms/output-tables |
| D3-125 | Marketplace | A provider lists data products. A consumer gets them. | Listings for datasets, notebooks, models, MCP servers, apps and agent skills. Public listings or a private exchange for named metastores. OpenSharing delivers the data. Roles: Marketplace admin (provider), `USE MARKETPLACE ASSETS` (consumer). 250 listings for each metastore. | GA | marketplace/; marketplace/private-exchange |

### 3.12 Data quality monitoring

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D3-126 | Anomaly detection | A user turns on freshness and completeness checks for all tables of a schema. | A background job on serverless compute. Freshness: a model for each table predicts the time of the next commit from the commit history. Completeness: a predicted range of rows for 24 hours. Scan frequency follows table popularity. Results go to `system.data_quality_monitoring.table_results` and to health indicators in the UI. | GA (2026-10-29); percent null and slices Beta | data-governance/unity-catalog/data-quality-monitoring/anomaly-detection/ |
| D3-127 | Data profiling | A user tracks statistics and drift of one table or one model's inference log. | Profile types: time series, inference, snapshot (4 TB maximum). Optional baseline table, slice expressions and custom metrics. Each refresh writes `<table>_profile_metrics` and `<table>_drift_metrics` and updates a dashboard. 100 monitors for each metastore. | GA (old name: Lakehouse Monitoring) | data-governance/unity-catalog/data-quality-monitoring/data-profiling/ |

### 3.13 Access from external engines

| ID | Capability | What the user does with it | How it works (mechanism, data structures, protocols) | Status | Source |
| --- | --- | --- | --- | --- | --- |
| D3-128 | Credential vending | An external engine gets a short-lived storage credential for one table or path. | `POST /api/2.1/unity-catalog/temporary-table-credentials` with `table_id` and `operation` (`READ` or `READ_WRITE`). The response has a cloud credential, `expiration_time` and `url`. Also for paths, volumes and model versions. | GA | external-access/credential-vending; SDK `GenerateTemporaryTableCredentialResponse` |
| D3-129 | Unity REST API and catalog commits | An external Delta client creates, reads and writes UC tables. | Supported clients: Apache Spark and DuckDB. Writes to managed Delta tables need catalog commits (table feature `delta.feature.catalogManaged`). Then UC is "the table's system of coordination". External clients cannot change `delta.*` properties or run `OPTIMIZE` and `VACUUM`. | GA (catalog commits 2026-05-08; external writes 2026-10-13) | external-access/unity-rest; release-notes/product/2026/may |
| D3-130 | Iceberg REST catalog | An Iceberg client reads and writes UC tables. | Endpoint `/api/2.1/unity-catalog/iceberg-rest`. Read and write for managed Iceberg tables. Read-only for foreign Iceberg tables and for Delta tables with Iceberg reads. UC blocks a commit that has duplicate data files. | GA | external-access/iceberg |
### 3.14 The 2026 release trend: the 30 most significant releases

Source: `release-notes/product/2026/january` to `november` (about 820 entries). The selection is mine. Releases are staged, so an account can get a feature a week or more after the date.

| # | Date | Release |
| --- | --- | --- |
| 1 | January 29 | Serverless workspaces are GA. Such a workspace has serverless compute and default storage from the start. |
| 2 | February 12 | AI Gateway (Beta), "the enterprise control plane for governing LLM endpoints and coding agents". The entry links to the Unity Gateway page. |
| 3 | March 11 | Databricks Assistant has the new name Genie Code. Its agent mode is GA. |
| 4 | March 19 | Real-time mode in Structured Streaming is GA. |
| 5 | April 1 | Customer-managed keys for Unity Catalog are GA. |
| 6 | April 2 | Governed tags are GA. |
| 7 | April 8 | Scoped personal access tokens are GA. |
| 8 | April 20 | Data Classification is GA. |
| 9 | April 28 | Attribute-based access control (ABAC) is GA. |
| 10 | May 8 | Catalog commits are GA. Unity Catalog coordinates commits to managed Delta tables. |
| 11 | May 21 | Managed Iceberg tables, foreign Iceberg tables and Iceberg v3 features are GA. |
| 12 | May 26 | Automatic identity management with Microsoft Entra ID is GA (Okta: July 3). |
| 13 | June 8 | External lineage is GA. |
| 14 | June 10 | Delta Sharing has the new name OpenSharing. |
| 15 | June 12 | Managed disaster recovery and the Mission Critical add-on are in Public Preview. |
| 16 | June 16 | Lakeflow Designer (no-code pipelines) is GA. |
| 17 | July 6 | Budgets are GA. |
| 18 | July 21 | Context-based ingress control for workspaces is GA. |
| 19 | July 22 | Transactions on managed Delta tables are GA (multi-statement, multi-table). |
| 20 | July 22 | Governance Hub is in Beta. |
| 21 | August 3 | Secrets in Unity Catalog are GA. |
| 22 | August 4 | Unity Gateway is GA: control of models, routes and MCP servers through Unity Catalog. |
| 23 | August 13 | SecureConnect is GA (shares from storage behind a firewall). |
| 24 | August 19 | Role-based access control (assume a group as a role) is GA. |
| 25 | August 28 | Unity Catalog Skills (Beta): agent skills are securables `catalog.schema.skill`. |
| 26 | August 31 | ABAC GRANT policies are GA for models and services. |
| 27 | September 8 | ABAC DENY policies are in Beta. |
| 28 | October 1 | Cross-engine ABAC is GA. External engines get filtered data. |
| 29 | October 13 | External writes to managed Delta tables are GA. |
| 30 | October 29 | Data quality anomaly detection is GA. |

Other releases that show the direction: request for access GA (October 28), `READ METADATA` GA (August 10), `INSERT`, `UPDATE` and `DELETE` privileges Beta (August 24), query text masked by default (August 26), Feature Views GA (October 12), Lakewatch Beta, a security log product (November 9), flows as securables Beta and Genie ZeroOps Beta (November 12).

The pattern in three points:

1. Unity Catalog grows from data to AI. Models, MCP servers, agents and skills are securables with the same grants, tags and policies.
2. The catalog becomes the commit coordinator and the policy point for all engines. Open APIs replace storage-level access.
3. Access control moves from grants on single objects to policies on tags, roles for a session, and defaults that fail closed.

## 4. User-facing surface

### 4.1 REST API resources (from the Go SDK interfaces)

Unity Catalog (`service/catalog`):

- `Metastores`: Create, Get, List, Update, Delete, Assign, Unassign, UpdateAssignment, Current, Summary, UndropMetastoreById. `AccountMetastores`, `AccountMetastoreAssignments`, `AccountStorageCredentials`.
- `Catalogs`, `Schemas`, `Functions`, `Connections`, `ExternalLocations`: Create, Get, List, Update, Delete.
- `Tables`: Create, Get, List, ListSummaries, Exists, Update, Delete. `TableConstraints`: Create, Delete.
- `Volumes`: Create, Read, List, Update, Delete.
- `RegisteredModels`: Create, Get, List, Update, Delete, SetAlias, DeleteAlias. `ModelVersions`: Get, GetByAlias, List, Update, Delete.
- `StorageCredentials`: CRUD and Validate. `Credentials`: CRUD, ValidateCredential, GenerateTemporaryServiceCredential.
- `Grants`: Get, GetEffective, List, ListEffective, Update.
- `Policies`: CreatePolicy, GetPolicy, ListPolicies, UpdatePolicy, DeletePolicy.
- `WorkspaceBindings`: Get, GetBindings, Update, UpdateBindings.
- `EntityTagAssignments`: Create, Get, List, Update, Delete.
- `ExternalMetadata` and `ExternalLineage`: CRUD on objects and relationships.
- `TemporaryTableCredentials`, `TemporaryPathCredentials`, `TemporaryVolumeCredentials`: one Generate operation each.
- `SecretsUc`: CreateSecret, GetSecret, ListSecrets, UpdateSecret, DeleteSecret.
- `AiGateway`: CRUD for model services, model provider services, MCP services and skills, and FinalizeSkill.
- `Rfa`: BatchCreateAccessRequests, GetAccessRequestDestinations, UpdateAccessRequestDestinations.
- `SystemSchemas`: Enable, Disable, List. `ResourceQuotas`: GetQuota, ListQuotas. `ArtifactAllowlists`: Get, Update.
- `QualityMonitors`: Create, Get, Update, Delete, RunRefresh, CancelRefresh, GetRefresh, ListRefreshes, RegenerateDashboard.

Identity (`service/iam`, `iamv2`, `oauth2`):

- `AccountUsersV2`, `AccountGroupsV2`, `AccountServicePrincipalsV2`, and the workspace forms `UsersV2`, `GroupsV2`, `ServicePrincipalsV2`: Create, Get, List, Patch, Update, Delete.
- `WorkspaceAssignment`: Get, List, Update, Delete. `CurrentUser`: Me.
- `Permissions` (workspace objects): Get, GetPermissionLevels, Set, Update.
- `AccountAccessControl`: GetAssignableRolesForResource, GetRuleSet, UpdateRuleSet. `AccessControl`: CheckPolicy.
- `AssumeGroup`: Create, Get, List and Delete for restricted sharing groups.
- `AccountFederationPolicy`, `ServicePrincipalFederationPolicy`: CRUD. `ServicePrincipalSecrets`: Create, List, Delete. `CustomAppIntegration`, `PublishedAppIntegration`: CRUD.

Settings, network and tokens (`service/settings`, `networking`):

- `AccountIpAccessLists`, `IpAccessLists`: Create, Get, List, Replace, Update, Delete.
- `NetworkPolicies`, `NetworkConnectivity` (configurations and private endpoint rules), `WorkspaceNetworkConfiguration`, `PrivateNetworkGateways`.
- `TokenManagement`: CreateOboToken, Get, List, Delete, permission operations. `Tokens`: Create, List, Update, Delete.
- One service for each setting: `RestrictWorkspaceAdmins`, `ComplianceSecurityProfile`, `EnhancedSecurityMonitoring`, `AutomaticClusterUpdate`, `DefaultNamespace`, `DisableLegacyAccess`, `DisableLegacyDbfs`, `DisableLegacyFeatures`, `PersonalCompute`, `EnableIpAccessLists`, `NotificationDestinations`, `WorkspaceConf`.

Account (`service/provisioning`, `billing`, `disasterrecovery`):

- `Workspaces`, `Credentials`, `Storage`, `Networks`, `PrivateAccess`, `VpcEndpoints`, `EncryptionKeys`.
- `Budgets` (with GetBudgetSpendStatus), `BudgetPolicy`, `BillableUsage` (Download), `LogDelivery`, `UsageDashboards`.
- `DisasterRecovery`: failover group CRUD, FailoverFailoverGroup, stable URL CRUD.

Sharing (`service/sharing`, `cleanrooms`, `marketplace`):

- `Shares`: Create, Get, ListShares, Update, Delete, SharePermissions, UpdatePermissions.
- `Recipients`: CRUD, RotateToken, SharePermissions. `RecipientFederationPolicies`. `RecipientActivation`: GetActivationUrlInfo, RetrieveToken.
- `Providers`: CRUD, ListShares, ListProviderShareAssets.
- `CleanRooms` (with CreateOutputCatalog), `CleanRoomAssets` (with CreateCleanRoomAssetReview), `CleanRoomAssetRevisions`, `CleanRoomAutoApprovalRules`, `CleanRoomTaskRuns`.
- `ProviderListings`, `ProviderExchanges`, `ProviderExchangeFilters`, `ProviderFiles`, `ProviderPersonalizationRequests`, `ConsumerListings`, `ConsumerInstallations`, `ConsumerFulfillments`, `ConsumerPersonalizationRequests`, `ConsumerProviders`.

Other: `TagPolicies` and `WorkspaceEntityTagAssignments` (`service/tags`), `DataClassification` (catalog configuration and RescanCatalog), `DataQuality` (monitors and refreshes), `Domains`, `Secrets` (workspace scopes, secrets and ACLs).

REST paths that the docs give:

- `GET /api/2.1/unity-catalog/permissions/{securable_type}/{full_name}`
- `GET /api/2.1/unity-catalog/effective-permissions/{securable_type}/{full_name}`
- `GET /api/2.1/unity-catalog/policies/{on_securable_type}/{on_securable_fullname}?include_inherited=true`
- `POST /api/2.1/unity-catalog/temporary-table-credentials`
- `POST /api/2.1/unity-catalog/secrets`
- `/api/2.1/unity-catalog/iceberg-rest` (Iceberg REST catalog)
- `/api/2.0/lineage-tracking/table-lineage` and `/api/2.0/lineage-tracking/column-lineage`
- `/api/2.1/accounts/{account_id}/settings/st_retention`
- `/api/2.1/accounts/{account-id}/scim/v2/`, `/api/2.0/account/scim/v2/` (with `/Me`), `/api/2.0/preview/scim/v2/`
- `/oidc/v1/token`

### 4.2 SQL statements and functions

- `GRANT`, `REVOKE`, `SHOW GRANTS`, `GRANT ... ON SHARE ... TO RECIPIENT`.
- `ALTER <securable-type> <name> OWNER TO <principal>`.
- `CREATE POLICY`, `DROP POLICY`, `SHOW POLICIES`, `DESCRIBE POLICY`, `SHOW EFFECTIVE POLICIES ON CATALOG or SCHEMA`.
- `ALTER TABLE ... SET ROW FILTER`, `ALTER TABLE ... ALTER COLUMN ... SET MASK`.
- `SET TAG ON TABLE <name> <key> = <value>`.
- `CREATE CATALOG or SCHEMA ... MANAGED LOCATION`, `ALTER CATALOG or SCHEMA SET MANAGED LOCATION`.
- `UNDROP`, `UNDROP VOLUME`, `SHOW VOLUMES DROPPED`, `DROP ... CASCADE or RESTRICT`.
- `CREATE RECIPIENT`, `CREATE SHARE` and share changes, `COMMENT ON`.
- Identity functions: `session_user()`, `is_account_group_member()`, `is_member()`.
- Policy functions: `has_tag()`, `has_tag_value()`, `get_tag_value()`, `get_column_tag_value()`, `has_identity_attribute_value()`, `has_identity_attribute_tag_match()`, `has_context_attribute()`, `has_context_attribute_value()`.
- The `secret` function for workspace secret scopes.

### 4.3 CLI and client configuration

- Seen in the docs: `databricks catalogs update <catalog> --isolation-mode ISOLATED`.
- Seen in the docs: `databricks workspace-bindings update-bindings catalog <catalog> --json '{"add": [...], "remove": [...]}'` and `databricks workspace-bindings get-bindings catalog <catalog>`.
- The Databricks CLI is GA since 2026-05-21. I did not read its command list. Its command groups follow the API services.
- Unified client authentication: environment variables `DATABRICKS_HOST` and `DATABRICKS_ACCOUNT_ID`, or a profile in `.databrickscfg`.
- OSS UC: `bin/uc user create --name ... --email ...`, `bin/uc permission create --securable_type catalog --name unity --privilege 'USE CATALOG' --principal <email>`, `bin/uc auth login`.

### 4.4 UI pages

- Account console: Workspaces, Catalog (metastores and metastore admin), User management, Security > Identity provider setup (Authentication, Identity management, Federation policies, Unified login, Emergency access), Settings, Previews, Usage, Governance (Data, AI, Cost, Tags).
- Workspace: Catalog Explorer with object tabs for overview, permissions, policies, lineage, insights, quality and workspaces. Governed Tags page with an Automations tab. Data classification results page.
- Workspace: Discover page and domain pages. Marketplace and the provider console. Clean Rooms. OpenSharing ("Share > OpenSharing").
- Workspace admin settings, the Previews page, and the role switcher for RBAC.

### 4.5 Information schema views (48 pages in the docs)

`abac_policy_definitions`, `catalog_privileges`, `catalog_provider_share_usage`, `catalog_tags`, `catalogs`, `check_constraints`, `column_masks`, `column_tags`, `columns`, `connection_privileges`, `connections`, `constraint_column_usage`, `constraint_table_usage`, `credential_privileges`, `credentials`, `external_location_privileges`, `external_locations`, `information_schema_catalog_name`, `key_column_usage`, `metastore_privileges`, `metastores`, `parameters`, `providers`, `recipient_allowed_ip_ranges`, `recipient_tokens`, `recipients`, `referential_constraints`, `routine_columns`, `routine_privileges`, `routines`, `row_filters`, `schema_privileges`, `schema_share_usage`, `schema_tags`, `schemata`, `share_recipient_privileges`, `shares`, `storage_credential_privileges`, `storage_credentials`, `table_constraints`, `table_privileges`, `table_share_usage`, `table_tags`, `tables`, `views`, `volume_privileges`, `volume_tags`, `volumes`.

### 4.6 System tables (all tables on the index page)

| Schema | Tables | What each one records |
| --- | --- | --- |
| `system.access` | `audit`, `table_lineage`, `column_lineage`, `clean_room_events`, `assistant_events`, `inbound_network`, `outbound_network`, `workspaces_latest` | Audit events. Read and write events on tables and columns. Clean room events. Messages to Genie Code. Denied inbound and outbound connections. Workspace metadata. |
| `system.billing` | `usage`, `list_prices` | Each billable usage record. The history of SKU prices. |
| `system.compute` | `clusters`, `node_types`, `node_timeline`, `instance_events`, `instance_pools`, `warehouses`, `warehouse_events` | Cluster configuration history. Node types. Node utilization. Instance state changes. Pool configuration history. Warehouse configuration history and events. |
| `system.lakeflow` | `jobs`, `job_tasks`, `job_run_timeline`, `job_task_run_timeline`, `pipelines`, `pipeline_update_timeline`, `zerobus_stream`, `zerobus_ingest` | Jobs, tasks and their runs with compute. Pipelines and their updates. Zerobus stream and ingestion events. |
| `system.lakeflow_pipeline_events_preview` | `pipeline_events` | Pipeline event log: lifecycle, flow progress, data quality metrics, errors. |
| `system.query` | `history` | Each statement on SQL warehouses and on serverless compute for notebooks and jobs. |
| `system.storage` | `predictive_optimization_operations_history`, `auto_upgrade_operations_history`, `table_metrics_history` | Predictive optimization operations. Automatic feature upgrades on managed tables. Storage size of managed tables. |
| `system.data_classification` | `results` | Column-level detections of sensitive data classes. |
| `system.data_quality_monitoring` | `table_results` | Freshness and completeness results, incidents and downstream impact. |
| `system.tags` | `governed_tags` | Versioned records of governed tag definitions. |
| `system.alert` | `alerts`, `alert_evaluation_history` | Alert configuration history. One row for each alert evaluation. |
| `system.ai_gateway` | `usage`, `external_model_spend` | Requests to model services with tokens and latency. Estimated spend on external models. |
| `system.serving` | `served_entities`, `endpoint_usage` | Served model metadata. Token counts for each request. |
| `system.mlflow` | `experiments_latest`, `runs_latest`, `run_metrics_history` | Experiments, runs and run metrics. |
| `system.marketplace` | `listing_funnel_events`, `listing_access_events` | Consumer impressions and requests on listings. |
| `system.sharing` | `materialization_history` | Materialization events for shared views, materialized views and streaming tables. |
| `system.replication` | `states` | Replication status for managed disaster recovery. |
| `system.lakebase` | several | Postgres telemetry: sessions, query plans, wait events, schema changes (7 days). |
| `system.information_schema` | 48 views | Metadata with automatic filters by privilege. |

## 5. Semantics that a re-implementation must get right

All quotes are from the doc pages in parentheses.

### 5.1 The access check for a data object

1. Three privileges are necessary. "All three are required. Having only the `SELECT` privilege on a table is not sufficient to read it if you lack `USE CATALOG` or `USE SCHEMA` on its parent objects." (`access-control/permissions-concepts`)
2. A workspace binding overrides grants. "Access from an unbound workspace is denied, even for users with explicit privilege grants on the catalog." (`access-control/workspace-catalog-binding`)
3. A read-only binding blocks all writes from that workspace.
4. `BROWSE` needs no usage privilege. "Users with `BROWSE` do not need usage privileges like `USE CATALOG` or `USE SCHEMA` to discover and view metadata." (`privileges-reference`)
5. Some privileges need a second one. For `MODIFY`: "The user must also have `SELECT` on the table". For `WRITE FILES`: a principal with only `WRITE FILES` "receives a `PERMISSION_DENIED` error". File changes in a volume need `READ VOLUME` and `WRITE VOLUME` (`volumes/privileges`).
6. The effective privilege set is a union. "The effective privileges on an object are the union of direct grants and any applicable GRANT policies." (`abac/grant-policies`)
7. A DENY policy wins. It "overrides any grant of the same privilege, including grants held through inheritance, group membership, or implicitly through object ownership." (`abac/deny-policies`)
8. Without the right compute mode there is no access. "If a cluster is not configured with standard or dedicated access mode, the cluster can't access data in Unity Catalog." (`requirements`)

### 5.2 Inheritance and ownership

1. "When you grant a privilege on a parent object, that privilege automatically applies to all current and future child objects." (`permissions-concepts`)
2. "Privileges granted on a metastore do not inherit to child objects." The exception is `READ METADATA`.
3. "Denials inherit downward the same way."
4. One owner for each object. "The owner can be a user, service principal, or group. The principal that creates an object becomes its initial owner."
5. "Ownership doesn't inherit downward in Unity Catalog. However, object owners do automatically have the ability to manage all child objects."
6. An owner has all capabilities, but no stored grant: "you won't see `ALL PRIVILEGES` returned when listing permissions using the Databricks API or with a `SHOW GRANTS` command."
7. Owners do not get `EXTERNAL USE SCHEMA` or `EXTERNAL USE LOCATION` by default.
8. Transfer rule: "only a metastore admin can transfer ownership of a view, function, or model to any user, service principal, or group in the account. Current owners and users with the `MANAGE` privilege are restricted to transferring ownership to their username or to a group that they are member of." (`manage-privileges/`)
9. Only a metastore admin can transfer ownership of a share.
10. Who sees grants: metastore admins, the owner, a user with `MANAGE` or `READ METADATA`, and the owner of the parent catalog or schema. Other users see only their own grants.

### 5.3 `MANAGE`, `ALL PRIVILEGES` and child privileges

1. `MANAGE` gives no data access. "Users with `MANAGE` are not automatically granted all privileges on the object." They "can explicitly grant themselves these privileges."
2. Usage rule for `MANAGE` (since 2026-08-03): "You need the usage privilege only on the container levels strictly *above* the level where you hold `MANAGE`". Data privileges "still require `USE CATALOG` and `USE SCHEMA`, even for users with `MANAGE`."
3. `ALL PRIVILEGES` is evaluated late. "`ALL PRIVILEGES` is evaluated at the time permissions checks are made." So an old grant includes new privilege types.
4. `ALL PRIVILEGES` "does not include the `EXTERNAL USE SCHEMA`, `EXTERNAL USE LOCATION`, `MANAGE`, or `READ METADATA` privileges."
5. A list of grants returns only `ALL PRIVILEGES`, not the implied privileges. A revoke of `ALL PRIVILEGES` removes the implied privileges also.
6. "Composite and child privileges are granted and revoked independently. Granting a composite privilege does not grant its child privileges, and revoking a composite privilege does not revoke any child privilege that was granted explicitly."
7. If a workspace admin's system group loses a privilege, the grant cannot go back to that group. "If you revoke a privilege from this system group, you can't grant it back to the group." (`admin-privileges`)

### 5.4 Views, functions and two identities

1. "Access to the underlying tables is checked against the identity of the view or function owner, while policies are evaluated against the identity of the querying user" (`abac/policy-evaluation`).
2. "the view owner must maintain permissions on the underlying data in order for view users to access the view." (`views/`)
3. On dedicated compute with DBR 15.3 or below, UC checks the view owner and the view user on the base data.
4. Only the owner can change a view definition. "Having the `MANAGE` privilege is insufficient." (`views/create-views`)
5. With an assumed role, `session_user()` returns the role name. Group functions use the memberships of the role, not of the user (`security/auth/rbac/abac-interaction`).

### 5.5 Row filters, column masks and ABAC policies

1. Evaluation in the catalog, for each table in the query (`abac/policy-evaluation`):
   - "Identifies all policies whose scope covers the queried table."
   - "For each of these policies, checks whether the querying user is in the `TO` list and not in the `EXCEPT` list."
   - "For each policy, evaluates whether the queried table matches the policy's conditions. ... Column conditions must match at least one column."
   - "If the policy applies, determines the effective row filter or column mask and sends it to the Databricks Runtime as part of the table metadata."
2. Enforcement in the engine: "The Databricks Runtime query planner translates the effective row filter or column mask into a secure view on top of the table scans".
3. One filter only. "Only one distinct row filter can be applied at query time for a given table and user. Similarly, only one distinct column mask per column can resolve at runtime for a given column and user."
4. A conflict is an error, not a merge. "If multiple distinct filters or masks apply to the same user and table (or column), Databricks blocks access and returns an error." Two policies with the same UDF and the same arguments do not conflict.
5. A table-level filter or mask conflicts with an ABAC filter or mask on the same target.
6. Fail closed. "Databricks only allows access to ABAC-secured tables when it can safely enforce all applicable policies." Old runtimes, clone, sharing and search index sync fail unless the principal is in `EXCEPT`.
7. A deleted dependency breaks queries. A deleted governed tag gives `INVALID_PARAMETER_VALUE.UC_ABAC_UNKNOWN_TAG_POLICY` for all tables in the policy scope. A deleted UDF gives `UC_DEPENDENCY_DOES_NOT_EXIST`.
8. Tag inheritance for policies: catalog to schema to table. "Tags don't propagate from tables to columns."
9. A tagged column cannot be dropped until the tag is removed.
10. Mask types: "Databricks casts the input column value to match the function's parameter type, and casts the function output to match the target column's data type." A failed cast is a run-time error.
11. With ANSI mode off, a type mismatch in a table-level filter gives `NULL` silently and can return all rows (`filters-and-masks/`).
12. Row filter and column mask policies add no access. "They do not grant permissions on their own."
13. A tag is a security boundary. "If a user can change tags on a data asset, they can change which policies apply to it."
14. A pipeline refresh evaluates policies with the pipeline identity. A filtered identity makes the materialized view "permanently" filtered.
15. Missing identity or context attributes resolve to `false`. An unknown `request.*` key is an evaluation error.
16. The engine protects masked values against leaks. An expression that can throw an error stops pushdown, because the error can show a value before the filter or the mask applies (`filters-and-masks/`).

### 5.6 Storage, paths and object lifecycle

1. Managed location: schema, then catalog, then metastore (`cloud-storage/managed-storage`).
2. Path rules (`volumes/paths`): "External locations can't overlap other external locations." "Volumes can't overlap other volumes." "Tables can't overlap other tables." "Tables and volumes can't overlap each other." "Managed storage locations can't overlap each other."
3. A managed table or volume gets a directory with a random name in the managed location.
4. Drop of a managed object: 7 days of recovery, then a purge. "It can delete the data files at any point from 7 days up to about 30 days after the delete."
5. Catalogs, schemas, views, functions and models cannot be recovered after a delete.
6. `DROP CATALOG` and `DROP SCHEMA` use `RESTRICT` by default.
7. Names: "Unity Catalog stores all object names as lowercase." Column names keep their case, and queries are not case-sensitive.
8. Credential vending needs `EXTERNAL USE SCHEMA`, which "must always be granted explicitly. Only the parent catalog owner can grant it." (`external-access/admin`)
9. External data access is off for each metastore by default.

### 5.7 Identity, tokens and audit

1. Workspace-local groups "cannot be used in Unity Catalog `GRANT` statements." (`requirements`)
2. An assumed role replaces the user's permissions. "While acting as the role, the user cannot access data or assets through their user identity." "A user can only act as one role at a time." (`security/auth/rbac/`)
3. OAuth access tokens are valid for one hour.
4. A federation policy matches the token subject exactly: "Databricks matches the policy subject against the `sub` claim exactly".
5. Unity Catalog audit events are account-level. "`workspace_id` is recorded as `0`. The originating workspace ID is included in `request_params.workspace_id`."
6. Audit separates two identities: "`run_by` is the identity that initiated the event, and `run_as` is the identity used for authorization."
7. SQL text in audit `request_params` is omitted unless the reader is an account admin or in the group `databricks_pii_access`.
8. When a workspace is deleted, its audit events older than 14 days are removed from the system table.
9. Token revocation is not automatic. "When users are deleted from the identity provider, Databricks automatically deactivates their accounts but does not automatically revoke tokens." (`automatic-identity-management/`)
10. A setting update uses an `etag` from a prior `GET` (`restrict-workspace-admins`).

### 5.8 Published limits (`resources/limits`)

| Resource | Limit | Scope | Fixed |
| --- | --- | --- | --- |
| Catalogs | 1,000 | Metastore | No |
| Schemas | 10,000 | Catalog | No |
| Tables | 10,000 | Schema | No |
| Tables | 1,000,000 | Metastore | Yes |
| Columns | 32,768 | Table | Yes |
| Volumes | 10,000 for a schema, 100,000 for a metastore | | No |
| Functions | 10,000 | Schema | No |
| Registered models | 1,000 for a schema, 5,000 for a metastore | | No |
| Model versions | 10,000 for a model, 100,000 for a metastore | | No, Yes |
| Connections | 1,000 | Metastore | No |
| Storage and service credentials | 1,000 | Metastore | No |
| External locations | 10,000 | Metastore | No |
| Privileges (grants) | 4,000 on a parent object, 1,000 on other objects | Object | No |
| Policies | 100 for a catalog, 100 for a schema, 50 for a table, 10,000 for a metastore | | No |
| Principals in a policy | 20 (`TO` and `EXCEPT`) | Policy | No |
| Secrets (UC) | 1,000 for a schema, 10,000 for a metastore | | No |
| Tags | 50 on an object, 1,000 column tags on a table | | Yes, No |
| Governed tags | 1,000 for an account, 500 values for a tag | | Yes |
| External metadata objects | 10,000 | Metastore | Yes |
| External lineage relationships | 100,000 | Metastore | Yes |
| Users and service principals | 10,000 (50,000 for new accounts) | Account | No |
| Groups | 5,000 (10,000 for new accounts) | Account | No |
| Nested group layers | 10 | Account | Yes |
| Direct group memberships | 1,500 | Account | Yes |
| IP access list values | 1,000 | Account, and each workspace | Yes |
| Secret scopes | 1,000 | Workspace | No |
| Workspaces | 10 (Premium), 50 (Enterprise) | Account | No |
| Shares, recipients, providers | 1,000, 5,000, 1,000 | Metastore | No |
| Clean rooms | 100 | Metastore | No |
| Data profiling monitors | 100 | Metastore | No |
| Failover groups | 100 for an account, 10 catalogs for a group | | No |
| Permissions API | 100 GET each second, 30 PATCH or PUT each second | Workspace | Yes |
| Secrets API | 1,100 requests each minute | Workspace | Yes |
| Token Management API | 40 requests each second | Workspace | Yes |

### 5.9 Documented delays

- A metastore admin change: "It can take up to 30 seconds".
- Governed tag permissions: "can take up to 30 seconds or longer to fully propagate".
- A tag change: "it can take a few minutes for the change to take effect."
- IP access lists: "can take a few minutes to take effect."
- Identity attributes: about five minutes after a sign-in.
- Tag propagation: "usually ... within minutes". New tables get a classification scan "typically ... within 24 hours".
- Audit log delivery: "typically logged within 15 minutes".
- A lower system-table retention waits seven days before it deletes data.

### 5.10 Network checks

1. "Block lists contain the IP addresses or subnets to block, even if they are included in the allow list."
2. The matched address is the TCP source. "Client-supplied `X-Forwarded-For`, `Forwarded`, and `X-Real-IP` headers don't change the matched address."
3. Two controls apply together. "A request must be allowed by the workspace's context-based ingress policy and by any workspace IP access lists."
4. One network policy for each workspace. One enforcement mode for each policy.
5. Restricted egress still permits UC external locations, listed destinations, and the APIs of the same workspace.

### 5.11 Sharing and clean rooms

1. A share is read-only. `SELECT` on a share goes to a recipient object.
2. If a provider deletes a share or a recipient, access stops for the recipients.
3. An open recipient downloads the credential file one time. A token lives for one year at most.
4. A table with a table-level filter or mask cannot be shared. A table with an ABAC policy can be shared only when the share owner is in `EXCEPT`. "The policy doesn't govern the recipient's access."
5. Clean room: "All collaborators in a no-trust clean room have equal privileges, including the creator". Each collaborator, but not the uploader, must approve a notebook. Collaborators see column names and types, not rows.
6. A clean room cannot get new collaborators after it is created. It cannot be renamed.

### 5.12 Lineage

1. Lineage visibility follows object permissions. Without `BROWSE` or `SELECT`, a node shows as masked.
2. "Lineage is not preserved for renamed catalogs, schemas, tables, views, or columns."
3. "Transactions emit lineage as each read and write occurs. Lineage events persist even if the transaction is rolled back."
4. A temporary table between two permanent tables does not appear. Lineage connects the permanent tables.
5. Records are a subset. "Records are only emitted when lineage can be inferred."

## 6. Pain points

### 6.1 Documented limitations of Unity Catalog

From `data-governance/unity-catalog/requirements`, unless a different page is given:

- One metastore serves one region. Data in a second region needs a second metastore and OpenSharing between them.
- Workspace-level groups "cannot be used in Unity Catalog `GRANT` statements." Automation must use the account endpoints.
- Managed tables accept only the `delta` or `iceberg` format.
- "Bucketing is not supported for Unity Catalog tables."
- A shallow clone works only from managed to managed, or from external to external.
- Writes to one path or one Delta table from workspaces in more than one region "can lead to unreliable performance if some clusters access Unity Catalog and others do not."
- Partition commands on external tables need partition metadata logging.
- Python UDFs need DBR 13.3 LTS or above. Scala UDFs on standard compute need DBR 14.2 or above.
- On dedicated compute, a workload must use the supported Spark thread pools. `ForkJoinPool` and Scala parallel collections are not supported.
- R workloads cannot use dynamic views on DBR 15.3 or below.
- Object names: lowercase only, 255 characters, no period, space or forward slash.
- Table-level row filters and column masks (`filters-and-masks/`): not on views, no Delta Lake APIs, no path-based access, no share of such tables, and no data from runtimes below 12.2 LTS.
- ABAC (`abac/requirements`): one distinct filter for each table and user, 20 principals for each policy, no deep or shallow clone, no enforcement in AI Search indexes, and failure on runtimes below 16.4.
- Lineage (`data-lineage`): no data before 2024-09-01, no lineage after a rename, no RDD lineage, no column lineage through UDFs, no job link for `runs submit`.
- System tables (`admin/system-tables/`): regional data, read-only, and no guarantee of recovery after a disaster. The docs "highly discourage" export.
- Customer-managed keys for Unity Catalog cover only catalogs on default storage. Terraform cannot configure them (`security/keys/cmek-unity-catalog`).
- Managed disaster recovery does not replicate managed volumes, secrets, ML models, serving endpoints, search indexes or shares (`admin/managed-disaster-recovery`).
- RBAC (`security/auth/rbac/limitations`): no alert management and no agent creation as a role. Lineage records the role but not the user.
- Identity attributes: users only, one value for each attribute, no API for the control list.
- Clean rooms: each collaborator must use Databricks. Ten collaborators maximum. Tables must be Delta or managed Iceberg.
- Secrets: a workspace scope has no per-secret access control. Workspace admins and users with permission can see secret values in spite of redaction.

### 6.2 Top open issues by reactions

Open-source Unity Catalog (`https://github.com/unitycatalog/unitycatalog/issues/<n>`, 3,587 stars, 551 open issues on 2026-11-24):

| Issue | Thumbs up | Title |
| --- | --- | --- |
| #43 | 33 | Allow custom S3 endpoint URLS |
| #137 | 12 | Lineage support for OSS version |
| #657 | 6 | BUG: problem: Unexpected value 'VIEW' |
| #1072 | 5 | On-Prem S3 compatible Object Storage Service support |
| #1324 | 5 | Unable to read/write from Minio in local scenario |
| #47 | 4 | Add Support for Azure Data Lake Storage for cloud storage |
| #716 | 4 | UC table operations on HDFS |
| #1071 | 4 | Support OAuth2 authentication to UC Spark Connector |
| #704 | 3 | Unity Iceberg rest catalog backed by HMS |
| #814 | 3 | Foreign catalogs |
| #1709 | 3 | Client OAuth: support secretless auth via OAuth2 client assertion / Azure workload identity federation |
| #199 | 2 | Governance |
| #159 | 2 | Add Auth to secure communication with Unity Catalog API |
| #839 | 2 | Why managed tables have to be coupled with coordinated commits |

Databricks Terraform provider, issues about Unity Catalog (`https://github.com/databricks/terraform-provider-databricks/issues/<n>`):

| Issue | Thumbs up | Title |
| --- | --- | --- |
| #1976 | 17 | Support `databricks_grant`, `databricks_permission` etc. resources |
| #4241 | 17 | Add tags for catalog and schema |
| #4053 | 16 | `databricks_metastore_data_access`: `is_default` is forcing replace on every `apply` |
| #4752 | 15 | Write-only Secret Values |
| #1936 | 13 | Add Account SCIM For Workspaces support |
| #4550 | 9 | Support for functions and column masks |
| #3506 | 9 | Create a workspace_bindings resource that can resolve configuration drift |
| #5414 | 8 | `databricks_permission_assignment` fails with "Principal not found in account" for Entra ID-only identities |
| #2583 | 7 | Renaming catalogs does not work |
| #3843 | 7 | Cannot create `read_only` external locations |

The migration tool `databrickslabs/ucx` has open epics for managed table migration (#103), mount path rewrite (#1109), streaming checkpoints (#492) and cluster policies (#311). Their reaction counts are 0 or 1.

What these lists show (my reading):

- Users of the open-source catalog ask first for storage that is not a public cloud: custom S3 endpoints, MinIO, HDFS.
- Users ask for lineage and for real authentication in the open-source server. The managed product has both.
- Users manage grants, tags and bindings as code. Drift and missing resource types are the frequent problems.
- Migration from the Hive metastore is a project with many steps. It needs its own tool.

### 6.3 Operational burden in the docs

- Access mode. Standard compute has no R and no RDD API. Dedicated compute needs serverless compute to read a filtered table, and the customer pays for it (`views/dynamic`).
- On dedicated compute, a `MERGE` or an append to a filtered table can put the source data in driver memory and cause out-of-memory errors (`compute/single-user-fgac`).
- Temporary result files for filtered reads grow without limit when S3 bucket versioning is on.
- ABAC policy conflicts block access to a table until an admin corrects them. The fix needs `SHOW EFFECTIVE POLICIES` and the information schema.
- Each pipeline identity, clone job and share owner must be in the `EXCEPT` list of each policy. The list has 20 principals at most.
- "The UI and API do not prevent deleting a governed tag that is referenced in an ABAC policy." The result is failed queries on all tables in the policy scope.
- Many features have a preview switch at the account or at the workspace. Preview features are not covered by compliance certifications.
- Many controls need the Enterprise tier or an add-on: IP access lists, private connectivity, egress control, customer-managed keys, the compliance profile.
- Cloud setup is manual work: IAM roles, bucket policies, KMS key policies, VPC endpoints, firewall rules for Kinesis (lineage).
- Tokens: Databricks "does not automatically revoke tokens" when the identity provider deletes a user. Open-recipient tokens from before 2025-12-08 that have a later expiration date, or none, expire on 2026-12-08.
- Storage is billed in the 7-day recovery period. The purge can take 30 days.
- Data residency: tag data "is stored as plain text and may be replicated globally". Governance Hub processes metadata in a US region.
- Behaviour changes in 2026: workspace entitlements became explicit (from 2026-06-15). Workspace object permissions will inherit from all account groups. `MANAGE` changed its usage rule (2026-08-03). Query text became masked by default (2026-08-26).

## 7. For a from-scratch competitor

Context for these lists: one self-hosted deployment on a small number of servers, no cloud control plane, one new engine. The lists use the IDs of section 3.

### MUST (a v1 is not credible without it)

- D3-01 to D3-08: the `catalog.schema.object` namespace with tables, views, volumes, functions and models. All other functions refer to these names.
- D3-20, D3-21, D3-24, D3-25: managed paths, overlap rules, drop with recovery, names and quotas. The catalog must own file paths, or grants have no force.
- D3-23: the information schema. SQL is the interface that tools expect for metadata.
- D3-27 to D3-32 and D3-34: GRANT and REVOKE, inheritance, usage privileges, ownership, `MANAGE`, `BROWSE`, `ALL PRIVILEGES`. This is the base model. Its rules are small and exact.
- D3-38: admin roles, with one role that can always repair access.
- D3-41: isolation of user code from the engine. Without it, a notebook user can read data before a check. This is the most difficult MUST.
- D3-51 with D3-05: dynamic views with identity functions. They give row and column security at low cost.
- D3-84, D3-85, D3-86: users, groups and service principals in one identity store. Grants go to groups.
- D3-89, D3-92, D3-94: OIDC sign-in for persons, client credentials for automation, and scoped tokens.
- D3-97: secrets as catalog objects. Pipelines need credentials that are not plain text.
- D3-46: sharing permissions on notebooks, pipelines and jobs.
- D3-74 and D3-81: an audit log and a query history. A security review asks for them first.
- D3-66: table lineage. Each catalog of 2026 has it. The engine can record it at plan time.
- D3-116: published limits for each object type.

### SHOULD (expected within a year)

- D3-49, D3-50, D3-52, D3-53, D3-54: filters, masks, tags, governed tags and tag-based policies. Databricks now recommends policies on tags before grants on single tables.
- D3-33, D3-35, D3-44, D3-45: `READ METADATA`, child privileges, access requests, roles for a session. They are small additions to the grant model.
- D3-13, D3-14: credentials and locations for object stores. The top open-source request is S3-compatible storage.
- D3-128, D3-130, D3-129: credential vending, an Iceberg REST endpoint, and commit coordination. Other engines can then read and write, which answers the lock-in question.
- D3-67, D3-68, D3-69: column lineage, external lineage and a lineage API.
- D3-77 to D3-80: system tables for usage, compute and jobs. Operators of their own servers need them for capacity.
- D3-87, D3-91, D3-93, D3-90: SCIM, OAuth for users, workload identity federation, MFA.
- D3-71, D3-72, D3-64: a catalog UI, comments, and a certified or deprecated mark.
- D3-126, D3-127: freshness and completeness checks, and table profiles with drift.
- D3-99, D3-104, D3-106: IP allow lists, keys under customer control, TLS between nodes.
- D3-117, D3-119: backup, restore and export. The operator owns recovery on self-hosted hardware.
- D3-120, D3-121, D3-122: shares over the open protocol.
- D3-09: models and tool servers as securables. This is the main 2026 direction, and it uses the same grants.
- D3-48: limits on what compute a user can start.
- D3-10 and D3-96 are covered by D3-97 in MUST. D3-36 comes with each new object type.

### LATER (rare, niche or legacy)

- D3-26: the Hive metastore and table ACLs. Legacy.
- D3-40, D3-22, D3-109 to D3-111, D3-115: many workspaces, bindings, an account console and Governance Hub. One deployment does not need them.
- D3-42: filter delegation from dedicated compute to serverless compute. It solves a problem of the Spark architecture.
- D3-55 to D3-60: GRANT and DENY policies, metastore-level policies, identity and context attributes, tag introspection, cross-engine filters.
- D3-61, D3-62, D3-63: classification with an LLM, tag automations, tag propagation.
- D3-65, D3-11, D3-12, D3-15 to D3-19: service policies, features, flows, service credentials, connections, external metadata, and the share and clean room securables.
- D3-70, D3-73: impact analysis, the Discover page and domains.
- D3-75, D3-76, D3-82, D3-83: verbose logs, log delivery to a bucket, network denial tables, product-specific system tables.
- D3-88, D3-95, D3-98: automatic identity management, identity attributes, external secrets.
- D3-100 to D3-103: ingress policies, PrivateLink, egress policies and NCCs. They are cloud network constructs.
- D3-105, D3-107, D3-108: keys for each catalog, compliance profiles, host monitors.
- D3-112, D3-113, D3-114: budgets in USD, usage policies and cost dashboards. A self-hosted product has no bill.
- D3-118: managed cross-region disaster recovery.
- D3-123, D3-124, D3-125: SecureConnect, Clean Rooms, Marketplace.
- D3-37, D3-39, D3-43, D3-47: external-use privileges, limits on workspace admins, the artifact allowlist, entitlements. They follow from other choices.

## 8. Not verified

- The internal design of the Unity Catalog service is not public. I found no source for its database, its cache rules or its consistency model. Section 5.9 has the only documented delays.
- The order of the checks in section 5.1 is not in the docs. The docs give each rule, not the sequence.
- A row filter excludes rows where the function returns `FALSE`. The docs that I read do not tell what a `NULL` result does.
- Status conflict: `securable-objects` tells that AI services are "currently in Beta". The release notes tell that Unity Gateway is GA (2026-08-04) and that GRANT policies on model, model provider and MCP services are GA (2026-08-31).
- Status conflict: the system tables index marks `system.access.audit` as Public Preview. The audit log reference recommends this table as the main interface.
- The SDK `Privilege` enum (commit `f8742575`) has 54 values. It does not have `INSERT`, `UPDATE`, `DELETE`, `CREATE MODEL VERSION`, `CREATE EXTERNAL METADATA`, `CREATE SECRET`, `READ SECRET`, `WRITE SECRET`, `REFERENCE SECRET`, `CREATE SERVICE`, `CREATE FLOW`, `READ FLOW`, `REFRESH FLOW` or `WRITE FLOW`. It has legacy values `CREATE`, `CREATE_VIEW`, `USAGE`, `READ_PRIVATE_FILES` and `WRITE_PRIVATE_FILES`. I did not test what the REST API accepts.
- The SDK `SecurableType` enum has `PIPELINE` and `STAGING_TABLE`. The docs page for securable objects does not describe them.
- CLI command names: I saw only `catalogs update` and `workspace-bindings` in the docs. Other names are not confirmed.
- I did not read the full audit log reference (311 KB). The count of event groups comes from its headings.
- I did not read each page for compliance standards, each SSO guide, each SCIM connector guide, most network pages below the overviews, and most system table schemas.
- The count of 112 classification tags is a count of distinct `class.*` names on one page.
- Pricing tiers ("Enterprise tier", add-ons) come from notes on the doc pages. I did not read the pricing page.
- Only the AWS docs were read. Azure and GCP can have different features, names and limits.
- All 2026 release entries after June 2026 are outside my own knowledge. They come only from the release note pages that I fetched on 2026-11-24. I did not check a second source for product names such as Unity Gateway, Genie One, Lakewatch and Genie ZeroOps.
- The selection of 30 releases in section 3.14 is my judgment.
- In the open-source repository I read `api/all.yaml` and three files in `docs/server/`. I did not read the server code, `api/control.yaml` or `api/delta.yaml`.
- The open-source issue counts are from `gh issue list` sorted by thumbs-up reactions on 2026-11-24.

