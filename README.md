# mdg-github-workflow-central

All reusable GitHub Actions workflows for `mitdo-garden`. Other repos only call them.

| Workflow | Purpose |
| --- | --- |
| `.github/workflows/provision-infra-resources.yml` | Plan and apply Terraform environments with AWS OIDC |
| `.github/workflows/deploy-ecs-service.yml` | Build and deploy one service to ECS |

`config.json` holds the accounts, regions and prd approvers used by `deploy-ecs-service.yml`.

Callers pin a tag (for example `@v1`). After a compatible change, move the tag;
after a breaking change, create a new one (`v2`).

For a private repo, set Settings > Actions > General > Access to
"Accessible from repositories in the organization".
