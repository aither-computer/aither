# Research

The capability inventories behind the roadmap. Research agents wrote them on
2026-11-24 from the public documentation and source code of Kubeflow and
Databricks, and from the Bend compiler, its issue tracker and bend-kit.

Roadmap issues in Linear cite rows of these files by ID (for example
`K1-61` or `B1-L06`).

| File | Prefix | Subject |
| --- | --- | --- |
| `b1-bend-constraints.md` | B1 | What Bend 2 can and cannot do today; speed evidence; reference designs |
| `k1-pipelines.md` | K1 | Kubeflow Pipelines, Kale, Elyra |
| `k2-training.md` | K2 | Kubeflow Trainer, MPI operator, SDK, Arena, Katib |
| `k3-notebooks-platform.md` | K3 | Kubeflow Notebooks and Workspaces, dashboard, tenants, install |
| `k4-serving-registry.md` | K4 | KServe, the model registry (Hub), MCP server, Spark operator, Feast |
| `d1-data-engineering.md` | D1 | Databricks tables (Delta Lake), compute, jobs, pipelines, streams, ingestion |
| `d2-sql-workspace.md` | D2 | Databricks SQL, notebooks, dashboards, developer tools, Lakebase |
| `d3-governance-security.md` | D3 | Unity Catalog, security, identity, administration |
| `d4-ml-ai.md` | D4 | MLflow, feature store, model serving, vector search, agents |

Each file marks what it could not verify in its last section. The agents
read the sources; they ran no competitor code. Treat a number as a fact
only when its row names a source.
