# Design decisions

Short records of the choices that differ from the original challenge spec
(`original-spec.txt`), or that a reviewer might reasonably question.

## 1. Cloudflare instead of Azure CDN / Front Door for HTTPS

**Context.** The original spec says to use Azure CDN. Azure CDN from Edgio was
shut down in January 2025, and Azure CDN Standard from Microsoft (classic)
accepts no new profiles and retires in September 2027. Its replacement, Azure
Front Door Standard, has a base fee of about $35/month.

**Decision.** Cloudflare's free tier handles DNS, TLS and edge caching in front
of the storage static website endpoint. All of it is managed in Terraform with
the `cloudflare` provider.

**Consequences.**

- About $35/month cheaper; the whole site runs for about $3/month.
- Azure Storage only answers to its own hostname. Origin Rules can't rewrite the
  Host header or SNI below Cloudflare's Enterprise plan, so a small Worker
  proxies the apex to the storage endpoint instead. Its request carries the
  storage hostname, which also keeps SSL mode at *Full (strict)*.
- Zone cache rules don't apply to the Worker's request to storage, so the Worker
  sets edge caching itself (24 hours), and each deploy purges everything.
- Cloudflare has no OIDC federation, so two narrowly scoped API tokens live in
  GitHub 5e. These are the only long-lived secrets in the project. The
  purge token is limited to the zone; the Terraform token also needs
  account-level Workers Scripts access to manage the Worker.  

## 2. Terraform instead of ARM templates

**Decision.** Terraform with `azurerm` 5.x and `cloudflare` 5.x. One tool
covers both clouds, and it's the more transferable skill. State is kept in Azure
Storage with Entra ID auth, and shared keys are disabled on that account.

**Bootstrap.** The state account, the app resource group, the CI identities
and their role assignments can't be created by the pipeline that depends on
them, so `infra/bootstrap` is a separate config, applied once, manually, with Owner
rights.

## 3. One repository instead of two

**Context.** The original spec uses separate front-end and back-end repos.

**Decision.** One repo with `infra/`, `api/` and `site/`, and two path-filtered
workflows.

**Consequences.**

- A reviewer sees the whole system from one link and one README.
- Terraform owns every resource, including the site's storage account, without
  passing values between repos.
- Separation is kept where it matters: each workflow uses its own Entra
  identity with its own permissions and GitHub Environment.

## 4. Azure Table Storage instead of Cosmos DB for Table

**Decision.** A Table Storage table in its own storage account.

**Why.**

- It costs effectively nothing and needs no capacity-mode decisions.
- Data-plane RBAC is straightforward, so the Function reaches it with its
  managed identity and no keys exist.

**Escape hatch.** The code uses `azure-data-tables`, which talks to both
services. Switching is a Terraform change plus one app setting.

## 5. Optimistic concurrency for the counter

The Table API has no atomic increment, and a plain read-modify-write loses
counts when requests overlap. The counter reads the entity's ETag, writes with
`If-Match`, and on a 412 retries with jittered exponential backoff, up to a
bounded number of attempts. When the retries are exhausted, the API returns 503
with `Retry-After`. The tests cover the race, exhausted retries and the backoff
schedule.

## 6. Least-privilege CI identities over OIDC

There are no client secrets anywhere. Two Entra applications are trusted
through GitHub OIDC federated credentials:

| Identity | Trusted subjects | Azure permissions |
| --- | --- | --- |
| `gha-<prefix>-infra` | PRs, `main`, environment `infra-prod` | Contributor on the app RG. RBAC Administrator on the app RG, limited by an ABAC condition to granting three storage data roles. Blob Data Contributor on the state container. |
| `gha-<prefix>-site` | environment `site-prod` | Storage Blob Data Contributor on the site storage account only. |

## 7. Apply re-plans instead of applying a saved plan

**Decision.** The apply job runs a fresh `terraform apply`, gated by required
reviewers on the `infra-prod` environment, instead of applying the plan file
from the plan job.

**Why.** Plan files contain sensitive values in clear text. In a public repo,
an uploaded workflow artifact is downloadable by anyone who can read the repo.

**Mitigation.** The reviewer reads the plan in the job summary before approving,
and the concurrency group keeps another apply from running in between.

## 8. Counting page loads, not unique visitors

The counter is a "visits" counter: one POST per page load. Deduplicating
visitors would need cookies or IP hashing, which brings in privacy
considerations a resume site doesn't need.
