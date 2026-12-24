# mdg-github-workflow-central

All reusable GitHub Actions workflows for `mitdo-garden`. Other repos only call them.

| Workflow | Purpose |
| --- | --- |
| `.github/workflows/terraform.yml` | Plan and apply Terraform environments with AWS OIDC |

Callers pin a tag (for example `@v1`). After a compatible change, move the tag;
after a breaking change, create a new one (`v2`).

For a private repo, set Settings > Actions > General > Access to
"Accessible from repositories in the organization".
