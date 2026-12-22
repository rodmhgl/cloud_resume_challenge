# Cloud Resume Challenge — Azure Edition (Revised, Dec 2026)

A revision of the original 16-step spec (`cloud_resume_challenge.txt`). It keeps the same structure and intent, but updates retired or retiring services, fills gaps in security and correctness, and removes leftovers from the AWS edition.

Changes from the original are marked **[Changed]** or **[New]**.

**Decisions for this build:**

- HTTPS through **Cloudflare**
- infrastructure in **Terraform**
- **one repository**
- **Azure Table Storage** for the counter
- AZ-900 waived (existing certifications already cover it)

The reasoning behind each is in [decisions.md](decisions.md).

---

## 1. Certification **[Waived]**

The original requires AZ-900 (Azure Fundamentals). It is waived for this build because higher-level certifications already cover it. List your existing certifications on the resume instead.

## 2. HTML

Write your resume in HTML. Not a Word doc, not a PDF.

## 3. CSS

Style your resume with CSS. It doesn't need to be fancy, but it must look like something other than raw HTML.

## 4. Static website

Deploy the HTML resume as an **Azure Storage static website** (the `$web` container). Don't use Netlify, GitHub Pages or Azure Static Web Apps. The point is to wire the pieces together yourself.

- Use a StorageV2 account with Standard LRS redundancy, which is enough for this project.
- Set `index.html` as the index document and add a `404.html` error document.

## 5. HTTPS **[Changed]**

The site must be served over HTTPS on your custom domain. The storage static website endpoint can't serve HTTPS on a custom domain by itself, so you need something in front of it.

> Azure CDN from Edgio was shut down in January 2025. Azure CDN Standard from Microsoft (classic) no longer accepts new profiles and retires on 30 Sep 2027. Do not build on either one.

**Decision: Cloudflare (free tier) as the HTTPS front end.** Azure Front Door Standard was the pure-Azure alternative, but its ~$35/month base fee is out of proportion for a resume site.

- Proxy the domain (orange cloud) to the storage static website endpoint (`<account>.z13.web.core.windows.net`).
- Storage doesn't recognise your custom hostname, so the request to the origin has to carry the storage hostname. Use a **Cloudflare Worker** on the apex route that proxies to the storage endpoint. Origin Rules can't do this on the free tier: Host header and SNI overrides need the Enterprise plan.
- Set SSL/TLS mode to **Full (strict)**. The `web.core.windows.net` certificate is valid for the origin hostname, so strict mode works because the Worker connects using that hostname.
- Turn on Always Use HTTPS, set minimum TLS to 1.2, and enable HSTS once the setup is stable.
- Set edge caching in the Worker's `fetch()` call, because zone cache rules don't apply to its request to storage. Make sure the API is never cached, which is automatic because it lives on a different hostname.
- Manage all of the above in **Terraform** with the `cloudflare` provider (see step 12). No clicking in the dashboard.

Document why you chose this in your blog post. Being able to explain a cost-versus-purity tradeoff is a good interview talking point.

## 6. DNS

Point a custom domain (about $10–15/year) at Cloudflare.

- **Cloudflare is the authoritative DNS.** Register the domain anywhere (Cloudflare Registrar sells at cost) and delegate its nameservers to Cloudflare.
- **Apex domains** (`example.com`): Cloudflare's CNAME flattening handles the apex automatically.
- Redirect `www` to the apex, or the apex to `www`, with a Cloudflare redirect rule. Pick one canonical host.
- Optional: put the API behind a subdomain such as `api.example.com`, using a Function App custom domain or a proxied record. Otherwise the front end calls the `*.azurewebsites.net` hostname directly.
- Manage all DNS records in Terraform.

## 7. JavaScript

Add a visitor counter to the page that shows how many visits the site has had. Write the JavaScript to call your API (step 9) with `fetch()` and render the result.

- **[New]** Decide what you're counting and document it:
  - *Page loads*: every request increments the counter. This is simplest.
  - *Unique visitors*: deduplicate, for example with a `localStorage` flag or a hashed-IP plus day key on the server.
- **[New]** Handle API failure gracefully. Hide the counter or show "—". Never leave the page broken.

## 8. Database **[Changed]**

**Decision: Azure Table Storage.** The counter's value lives in a database. The two options were:

- **Azure Cosmos DB for Table, serverless capacity mode** (the original recommendation). It costs almost nothing at this scale. Note that serverless accounts can't use the Cosmos free-tier discount.
- **Azure Table Storage** (in a storage account). It is cheaper and simpler, and it uses the same API.

Both options are reached through the `azure-data-tables` Python SDK. If you code against that SDK, you can switch between them by changing only the endpoint and configuration.

## 9. API

Don't talk to the database directly from JavaScript. Build an API with an **Azure Functions HTTP trigger** that reads the count, increments it and returns it.

- **[New] CORS:** configure the Function App's allowed origins to be exactly your custom domain or domains. Never use `*`.
- **[New] Concurrency:** the Table API has **no atomic increment**, so a naive read-modify-write loses counts when requests overlap. Use optimistic concurrency:
  1. Read the entity and its ETag.
  2. Write the update with `match_condition=MatchConditions.IfNotModified`.
  3. If the write fails with a 412 (Precondition Failed), retry with backoff and a bounded number of attempts.
- **[New] Auth to the database:** prefer a **managed identity** with data-plane RBAC over connection strings.
  - Table Storage: use the *Storage Table Data Contributor* role.
  - Cosmos for Table: use Cosmos DB data-plane RBAC.
  - If you must use a key, keep it in **Key Vault** and reference it from app settings. Never put it in code or the repo.
- Return JSON (`{"count": 123}`) with the correct status codes.

## 10. Python

Write the Function in **Python** using the **v2 programming model** (decorator-based `function_app.py`) and the Azure SDK (`azure-data-tables` and `azure-identity`).

- Use a currently supported Python version that Flex Consumption supports (see step 12).
- Keep the business logic (the increment-with-retry) in a plain module that is separate from the HTTP handler, so it is easy to test.

## 11. Tests

Write tests for your Python code with **pytest**. At minimum, cover:

- **Unit tests** for the counter logic, using a mocked table client:
  - first visit, where the entity doesn't exist yet
  - normal increment
  - an ETag conflict followed by a successful retry
  - retries exhausted
- **HTTP handler tests**: status codes and response shape.
- **[New] Smoke test** that runs after deployment in the pipeline: call the live endpoint and assert that the count is returned and increases.

Optional: integration tests against **Azurite** (the local storage emulator) in CI.

## 12. Infrastructure as Code **[Changed]**

Don't create resources by clicking around in the portal. **Decision: Terraform** (in place of the original's ARM templates), using:

- the `azurerm` provider for the Azure resources
- the `cloudflare` provider for the DNS zone records, the origin Worker and its route, redirect rules and SSL settings

Define **all** of these resources in code:

- Function App and its plan
- database
- storage accounts, including static website hosting
- managed identity and role assignments
- Application Insights
- the Cloudflare configuration listed above

**State backend:** store state in an Azure Storage account using `use_oidc = true` and `use_azuread_auth = true`, so there are no access keys anywhere.

- The state account itself is a chicken-and-egg problem. Create it with a small, separate bootstrap configuration (or a one-time script) and document that step in the README.
- Pin provider versions and commit `.terraform.lock.hcl`.

**Hosting plan: Flex Consumption.**

- Python Functions only run on Linux, and Linux Consumption is being retired in favor of Flex Consumption.
- Flex needs a **deployment storage container** and a `functionAppConfig` block (runtime, version, scaling, instance memory). Examples written for the older Consumption plan will **not** work as-is.

Also include:

- **Application Insights** with a Log Analytics workspace, so you can see failures.
- A **budget alert** on the resource group (for example $10/month) so a surprise bill can't sneak up on you.
- Tags on every resource (`project`, `env`, `owner`).

## 13. Source control

**Decision: one repository** (`infra/`, `api/`, `site/`). Put your code in GitHub. You can use either layout:

- **Two repos** (the original approach): `resume-backend` (IaC, Function, tests) and `resume-frontend` (HTML, CSS, JS).
- **One repo** with path-filtered workflows (`backend/**` and `frontend/**`). This is just as valid and easier to manage.

Add branch protection on `main` so changes go through PRs with passing checks.

## 14. CI/CD — back end **[Changed]**

Set up a GitHub Actions workflow that runs on pushes and PRs touching back-end code:

1. **Lint and test**: run `ruff` and `pytest`. A failure blocks everything after it.
2. **Validate the IaC**: run `terraform fmt -check`, `validate` and `plan`. Post the plan as a comment on PRs.
3. **On merge to `main`**, deploy the infrastructure with `terraform apply`, gated by required reviewers on a GitHub Environment.
   - **Don't** upload the plan file as an artifact to apply later. Plan files contain sensitive values in clear text, and in a public repo anyone who can read the repo can download artifacts.
   - Instead, review the plan in the job summary, then let the gated job re-plan and apply.
4. **Deploy the Function code** with `Azure/functions-action` or `az functionapp deployment source config-zip`. This is a separate step: deploying the template does not deploy your code.
5. **Smoke test** the live endpoint.

(The original's wording, "packaged and deployed", came from AWS SAM. Terraform has no packaging step.)

## 15. CI/CD — front end **[Changed]**

Set up a GitHub Actions workflow that runs on pushes touching front-end code:

1. Upload the site to the `$web` container with `az storage blob upload-batch --overwrite` (or `azcopy sync`).
2. **Purge the Cloudflare cache**: call the purge-cache API, purging everything, because the Worker caches under the storage hostname and not the site's URLs.
3. Optional: run an HTML validator or Lighthouse check before uploading.

### Credentials (applies to steps 14 and 15) **[New]**

**Don't commit Azure credentials, and don't store long-lived secrets in GitHub either.** Use **OIDC (workload identity federation)**:

- Create an Entra app registration or a user-assigned managed identity. Do this in a one-time **bootstrap** Terraform config, because the pipeline can't create the identity it logs in with.
- Add a federated credential scoped to your repo, plus a branch or environment (for example `repo:<owner>@<owner-id>/<repo>@<repo-id>:environment:site-prod`).
  - This is GitHub's immutable subject format: the numeric owner and repo IDs stop someone who later takes over a recycled name from matching the trust.
  - Entra needs an exact match. A subject without the IDs (`repo:<owner>/<repo>:...`) fails with `AADSTS700213` when the repo's tokens include them.
- Use `azure/login` with `client-id`, `tenant-id` and `subscription-id`. None of these values are secret, and there is no client secret at all.
- Grant **least privilege**: scope the role to the resource group, not the subscription. The front-end pipeline only needs *Storage Blob Data Contributor* on the site's storage account.
- Terraform also needs a role assignment on the state storage account: *Storage Blob Data Contributor*, scoped to the state container.
- Use **GitHub Environments** with required reviewers for production deploys.
- Cloudflare has no OIDC support, so its API tokens go in GitHub Secrets. Use two tokens, each limited to the single zone where Cloudflare allows it:
  - **Terraform token**: Zone DNS Edit, Zone Settings Edit, Workers Routes Edit, and edit rights for the redirect rules. Managing the Worker script also needs Workers Scripts Edit, which is an account-level permission.
  - **Front-end token**: Cache Purge only.

## 16. Blog post

Link a short blog post from your resume describing what you learned. Dev.to, Hashnode or your own site all work.

Good topics:

- Your HTTPS decision (step 5) and its cost
- The ETag concurrency bug you avoided, or hit
- Setting up OIDC instead of secrets
- Flex Consumption gotchas
- What you'd do differently

---

## Stretch goals (optional) **[New]**

- **Monitoring and alerting**: an Application Insights availability test on the site and the API, with alerts sent by email.
- **Rate limiting**: protect the counter from abuse. If the API is proxied through Cloudflare, use a Cloudflare rate-limiting rule. Otherwise use a simple per-IP throttle in the Function.
- **Dev and prod environments**: deploy PR previews or a `dev` environment from the same IaC with different parameters.
- **Security scanning**: Dependabot, CodeQL, and `checkov` or `tfsec` on the IaC.
- **Diagram**: add an architecture diagram to the README.

## Reference architecture

```
Browser ──HTTPS──▶ Cloudflare (DNS, TLS, cache) ──▶ Storage static website ($web)
   │
   └── fetch() ──HTTPS──▶ Function App (Flex Consumption, Python)
                               │  managed identity
                               ▼
                         Cosmos DB for Table (serverless) / Table Storage
                               │
                        Application Insights

GitHub Actions ──OIDC──▶ Azure (terraform apply, function deploy, blob upload)
               ──API token──▶ Cloudflare (terraform apply, cache purge)
```

## Estimated monthly cost

| Item | Monthly |
|---|---|
| Cloudflare (free tier) | $0 |
| Storage, Functions, Table/Cosmos, App Insights, Terraform state | < $2 |
| Domain (amortized) | ~$1 |
| **Total** | **~$3/month** |

(For comparison, Azure Front Door Standard would add about $35/month.)
