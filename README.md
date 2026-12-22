# Cloud Resume Challenge

My résumé as a static website on Azure, built for the [Cloud Resume Challenge](https://cloudresumechallenge.dev/). Azure Storage hosts the site, and Cloudflare serves it over HTTPS on a custom domain. A visitor counter on the page calls a Python Azure Function, which stores the count in Azure Table Storage. Terraform defines all of the infrastructure, and GitHub Actions deploys it over OIDC, with no stored Azure credentials.

<!-- Live site: add the link once it's deployed. -->

The full spec is in [docs/spec.md](docs/spec.md), and the reasons behind the main choices are in [docs/decisions.md](docs/decisions.md).

## Repository layout

| Path | Contents |
| --- | --- |
| `infra/bootstrap/` | One-time Terraform for remote state and the CI identities (see [Bootstrap](#bootstrap)) |
| `infra/` | Main Terraform config: storage, Function App, Table Storage, monitoring, Cloudflare (in progress) |
| `api/` | Python Azure Function for the visitor counter, and its tests (in progress) |
| `site/` | The résumé: HTML, CSS and JavaScript (in progress) |
| `docs/` | Spec and design decisions |

## Bootstrap

`infra/bootstrap` creates the things the rest of the project depends on, so it runs once, by hand, from your own machine:

- a resource group, storage account and `tfstate` container for Terraform remote state
- the app resource group (`rg-<prefix>-prod`) that the main config deploys into
- two Entra ID app registrations that GitHub Actions signs in as over OIDC (no client secrets):
  - `gha-<prefix>-infra`: Terraform plans and applies, and the API deploy
  - `gha-<prefix>-site`: the front-end deploy

### What it creates

#### Terraform state backend

- `random_string.suffix`: a 6-character lowercase suffix that makes the storage account name globally unique.
- `rg-<prefix>-tfstate`: the resource group that holds the state storage.
- `st<prefix>tf<suffix>`: the state storage account. Standard LRS, HTTPS only, minimum TLS 1.2, no public blobs.
  - Shared access keys are turned off, so only Entra ID sign-in works. The provider sets `storage_use_azuread = true` so Terraform itself can still manage the container.
  - Blob versioning is on, and deleted blobs and containers are kept for 14 days.
  - It has `prevent_destroy`, so Terraform won't delete it.
- `tfstate`: a private container.
- **Storage Blob Data Contributor** on that container for you, the person running the apply. You need it to migrate the state and to run plans locally.

#### App resource group

- `rg-<prefix>-prod`: the resource group the main config deploys into.

#### CI identity for infrastructure and the API (`gha-<prefix>-infra`)

- An Entra app registration and its service principal, both owned by you.
- Three federated credentials, one for each kind of GitHub token it accepts. `<repo>` is GitHub's immutable form, `<owner>@<owner-id>/<name>@<repo-id>`:
  - pull requests (`repo:<repo>:pull_request`), for PR plans
  - the main branch (`repo:<repo>:ref:refs/heads/main`), for plans on main
  - the GitHub Environment `infra-prod` (`repo:<repo>:environment:infra-prod`), for gated applies
- Role assignments:
  - **Contributor** on the app resource group.
  - **Role Based Access Control Administrator** on the app resource group, with an ABAC condition. It can create and delete only assignments of **Storage Blob Data Contributor**, **Storage Blob Data Owner** and **Storage Table Data Contributor**. That lets the main config grant the Function app's managed identity its data-plane roles, without letting the identity hand out Owner or anything else that would raise its own access.
  - **Storage Blob Data Contributor** on the `tfstate` container.

#### CI identity for the front-end deploy (`gha-<prefix>-site`)

- An app registration and service principal, with one federated credential, for the `site-prod` environment only.
- Bootstrap gives it no Azure roles. Its only permission, **Storage Blob Data Contributor** on the site's storage account, is granted by the main config, because the main config owns that account. That's why bootstrap outputs `site_deployer_principal_id`: you pass it into the main config.

#### Outputs

- The tenant and subscription IDs, both client IDs, the site principal's object ID, and the names of both resource groups and the state storage account.
- `github_setup_commands`: the `gh variable set` commands that configure the repository (step 5).

### Design notes

- No Azure secrets anywhere: CI signs in with OIDC, and the state account accepts Entra ID only. Cloudflare has no OIDC federation, so its two narrowly scoped API tokens (one for Terraform, one that can only purge the cache) are the project's only long-lived secrets, kept in GitHub Secrets.
- Least privilege:
  - No identity has access at the subscription level. The infra identity has roles on the app resource group, plus blob access on the `tfstate` container. The site identity has a role on the site's storage account only.
  - The infra identity can hand out only three specific data-plane roles.
  - The site identity can only manage blobs (read, write and delete) in the site's storage account, and only from the `site-prod` environment.
  - Applies use their own token subject (the GitHub Environment), so you can require reviewers in GitHub. That gate is enforced by the workflows, not by Azure: tokens from pull requests and `main` sign in as the same infra identity, with the same write roles, so a workflow on those triggers could apply without review.
- Separate state: bootstrap keeps its own state file, and the main config's state lives in the account bootstrap creates.

### Prerequisites

- Terraform `~> 1.17.0`
- Azure CLI, signed in: `az login`
- GitHub CLI, signed in: `gh auth login`
- In Azure, on the target subscription: **Owner**, or **Contributor** plus **User Access Administrator** or **Role Based Access Control Administrator** (bootstrap creates role assignments)
- In Entra ID: permission to create app registrations (on by default for members, otherwise **Application Developer**)

### 1. Select the subscription

```bash
az account set --subscription "<subscription name or id>"
export ARM_SUBSCRIPTION_ID=$(az account show --query id -o tsv)
```

The azurerm provider needs `ARM_SUBSCRIPTION_ID`, and bootstrap reads the tenant and subscription from whichever account is active.

### 2. Set the variables

Create `infra/bootstrap/terraform.tfvars` (`*.tfvars` is gitignored):

```hcl
github_repository    = "rodmhgl/cloud_resume_challenge"
github_owner_id      = 1171339
github_repository_id = 1501240282

# Optional; defaults shown
# prefix            = "crc"       # 2-8 lowercase letters or digits
# location          = "eastus2"
# infra_environment = "infra-prod"
# site_environment  = "site-prod"
# tags              = {}
```

All three must match the repository exactly: together they form the subject of the OIDC federated credentials. To look up the IDs:

```bash
gh api repos/<owner>/<name> --jq '"github_owner_id      = \(.owner.id)\ngithub_repository_id = \(.id)"'
```

### 3. Apply with local state

```bash
cd infra/bootstrap
terraform init
terraform plan -out=tfplan
terraform apply tfplan
```

The first run uses local state because the state storage account doesn't exist yet.

### 4. Move the bootstrap state into the storage account

`terraform.tfstate` is now on your disk only. Move it into the container that bootstrap just created.

1. Add a backend block to the `terraform {}` block in `main.tf`:

   ```hcl
   backend "azurerm" {}
   ```

2. Create `infra/bootstrap/backend.hcl` (gitignored) from the outputs:

   ```bash
   cat > backend.hcl <<EOF
   resource_group_name  = "$(terraform output -raw tfstate_resource_group_name)"
   storage_account_name = "$(terraform output -raw tfstate_storage_account_name)"
   container_name       = "tfstate"
   key                  = "bootstrap.tfstate"
   use_azuread_auth     = true
   EOF
   ```

3. Migrate:

   ```bash
   terraform init -migrate-state -backend-config=backend.hcl
   ```

   Answer `yes` when Terraform asks to copy the state. Bootstrap gave you **Storage Blob Data Contributor** on the container. If you get a 403, wait a few minutes for the role assignment to propagate and retry.

4. Check that the state is remote, then delete the local copies:

   ```bash
   terraform state list
   rm -f terraform.tfstate terraform.tfstate.backup
   ```

From now on, run `terraform init -backend-config=backend.hcl` after a fresh clone.

### 5. Configure the GitHub repository

The `github_setup_commands` output holds the `gh variable set` commands for the nine repository variables that come from bootstrap (`AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`, `AZURE_INFRA_CLIENT_ID`, `AZURE_SITE_CLIENT_ID`, `APP_RESOURCE_GROUP`, `AZURE_LOCATION`, `TFSTATE_RESOURCE_GROUP`, `TFSTATE_STORAGE_ACCOUNT`, `SITE_DEPLOYER_PRINCIPAL_ID`). None are secrets, so they're plain variables. Run them from inside the repository:

```bash
terraform output -raw github_setup_commands | bash
gh variable list
```

Then create the two GitHub Environments the federated credentials trust. Add required reviewers in **Settings → Environments** if you want applies gated:

```bash
gh api -X PUT "repos/{owner}/{repo}/environments/infra-prod"
gh api -X PUT "repos/{owner}/{repo}/environments/site-prod"
```

### 6. Hand off to the main config

The main config reads its state from the storage account above, and needs `site_deployer_principal_id` (the `SITE_DEPLOYER_PRINCIPAL_ID` variable) to grant the site identity write access to the site's storage account.

### 7. Configure the site deploy

Once the main config has created the site's storage account, add the three settings that `.github/workflows/deploy-site.yml` needs and bootstrap can't supply. Run these from inside the repository:

```bash
gh variable set SITE_STORAGE_ACCOUNT --body "<storage account name>"   # st<prefix>web<suffix>, in rg-<prefix>-prod
gh variable set CLOUDFLARE_ZONE_ID --body "<zone id>"
gh secret set CLOUDFLARE_PURGE_TOKEN                                   # prompts for the value
```

- `CLOUDFLARE_ZONE_ID` must be the same value as `cloudflare_zone_id` in the main config. The dashboard shows the account ID right beside it; using that one makes the purge fail with a 401.
- `CLOUDFLARE_PURGE_TOKEN` is a Cloudflare API token with only **Zone → Cache Purge → Purge**, limited to this zone. Save the raw token, without a `Bearer ` prefix.

Then push a change to `site/`, or start a deploy by hand with `gh workflow run deploy-site.yml`.

### Changing or removing bootstrap

- Rerun steps 3 and 5 after you change any variable. A new `prefix`, `github_repository` or GitHub ID changes resource names and OIDC subjects.
- The state storage account has `prevent_destroy`, so `terraform destroy` fails until you remove that lifecycle rule. That protection is deliberate: the account holds the state for every stack.

## License

Code is licensed under the [MIT License](LICENSE). Résumé content in `site/` is © Rod Stewart, all rights reserved.
