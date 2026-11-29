# EKS multi-account lab

A hands-on lab, ordered by what matters most:

1. **GitHub Actions managing QA and prod**, each in its own AWS account
2. **Kubernetes on AWS** (EKS)
3. **Cognito** for external (customer) users

## How to use this tutorial

Each phase has:

- **Why**: the problem it solves, and how companies usually handle it
- **Tasks**: checkboxes; tick them in your own repo as you go
- **Done when**: a concrete check that proves it works
- **Questions**: things you should be able to answer afterwards
- **Hints**: collapsed. Try first, open them when you're stuck.

### What's provided vs. what you build

| Provided | You build |
|---|---|
| `terraform/bootstrap/`: S3 state bucket per account | OIDC trust + IAM roles for CI |
| `terraform/platform/`: VPC, EKS, node group, add-ons, ECR | GitHub environments, rulesets, CODEOWNERS |
| The demo app / container code (ask for it in Phase 7) | Every workflow: plan, promote, build, deploy |
| | Load balancer controller + Pod Identity, Cognito, DNS/TLS |

## The target picture

```mermaid
flowchart LR
  dev[You] -->|PR / merge| gh[GitHub Actions]
  gh -->|OIDC token<br/>env: qa| qaRole[QA account<br/>deploy role]
  gh -->|OIDC token<br/>env: prod<br/>after approval| prodRole[Prod account<br/>deploy role]
  qaRole --> qaEks[EKS QA]
  prodRole --> prodEks[EKS prod]
  user[External user] --> alb[ALB + Cognito login] --> prodEks
```

Pipelines you'll end up with. Infra and app are **separate pipelines**, as at most companies: they change at different rates, and an app deploy shouldn't wait on an infra plan.

```
Infra (terraform/**)
  PR opened ──► fmt/validate + plan QA & prod (read-only)
  merge ─────► apply QA ──► plan prod ──► approval ──► apply prod (the reviewed plan)

App (app/**)
  merge ─────► build image once ──► deploy QA ──► smoke test ──► approval ──► deploy SAME digest to prod
```

### Cost (always-on, us-east-1, approximate)

| | QA | Prod |
|---|---|---|
| EKS control plane | $73/mo | $73/mo |
| NAT gateways | 1 × ~$33/mo | 3 × ~$33/mo |
| Nodes (t3.medium) | 2 × ~$30/mo | 3 × ~$30/mo |
| **Total** | **~$5–6/day** | **~$8–9/day** |

Load balancers (Phase 7) add roughly $16+/mo each. Every public IPv4 address (the NAT EIPs, and each ALB's IPs) costs another ~$3.60/mo. See [Teardown](#teardown) when you're done.

---

## Phase 0: Prerequisites

- [ ] Tools: `terraform` ≥ 1.10, `aws` CLI v2, `kubectl`, `helm`, `docker`, and the GitHub CLI (`sudo pacman -S github-cli`, then `gh auth login`)
- [ ] Add SSO profiles for the two accounts to `~/.aws/config`, next to your existing ones:

  ```ini
  [profile lab-qa]
  sso_session = lab
  sso_account_id = <QA account id>
  sso_role_name = AdministratorAccess
  region = us-east-1

  [profile lab-prod]
  sso_session = lab
  sso_account_id = <prod account id>
  sso_role_name = AdministratorAccess
  region = us-east-1
  ```

- [ ] Create a **free GitHub Organization**, with a **public** repo in it and a team called `platform` that you're a member of
- [ ] Decide on a **domain** now, even though you won't use it until Phase 8: Cognito login on a load balancer only works over HTTPS, which needs a certificate, which needs a domain you control

**Done when:** `aws sts get-caller-identity --profile lab-qa` and `--profile lab-prod` each return the account you expect.

---

## Phase 1: Terraform state (provided)

**Why.** Terraform records what it created in a *state* file. Teams keep it in a shared, locked, versioned place, never on a laptop. Each account gets its own bucket, so a mistake or breach in QA can't touch prod's state. The bucket can't keep its own state before it exists, so a human runs this step once, locally.

**How companies do it:** both a bucket per account (this lab) and one central bucket in a dedicated "infra" or "shared services" account are common. Larger companies also split state by lifecycle (network, cluster, cluster add-ons) so one `apply` can't break everything. This lab keeps a single platform state to stay simple.

**Tasks**

- [ ] `terraform/bootstrap/qa`: `terraform init` → `terraform apply`
- [ ] Follow the steps in `terraform/bootstrap/qa/backend.tf` to move its state into the new bucket
- [ ] Do the same for `prod`
- [ ] Commit the uncommented `backend.tf` files

**Done when:** `aws s3 ls s3://lab-k8s-tfstate-<id>/bootstrap/ --profile lab-qa` lists a state file, and there are no `terraform.tfstate` files left locally (prod too).

**Questions**

- What's inside a state file, and why is it sensitive?
- What does `use_lockfile = true` protect you from?
- Why is there a bucket per account rather than one central bucket?

---

## Phase 2: Let AWS trust GitHub (OIDC)

**Why.** Long-lived AWS access keys stored in GitHub secrets are how companies get breached. Instead, GitHub gives each job a short-lived signed token (OIDC), and AWS exchanges it for temporary credentials, but only if the token's claims match the IAM role's trust policy. **That trust policy is your real security boundary.**

**How companies do it:** a separate role for each combination of repository, environment and privilege level. A read-only role for plans, a deploy role for applies, and the prod deploy role only works from jobs that passed prod's protection rules. In bigger organizations a platform/security team creates these roles (often during account setup), and the teams whose pipelines use them can't edit them.

**Tasks** (in both accounts; you choose where the Terraform lives)

- [ ] Create an IAM OIDC identity provider for `token.actions.githubusercontent.com`
- [ ] Create a **read-only** role for plan jobs
- [ ] Create a **deploy** role for apply jobs
- [ ] Write trust policies that check both `aud` and `sub`. Decide exactly what `sub` each role accepts.
- [ ] Make sure the read-only role can still take the Terraform state lock

**Done when:** for each role you can say exactly which GitHub job can assume it, and why nothing else can. Prove it: a throwaway workflow on a feature branch that tries to assume the **prod deploy** role must fail.

**Questions**

- Walk through the token exchange step by step: who signs what, and who checks what?
- Why does `repo:my-org/*` in a trust policy make a security reviewer nervous?
- Your deploy role can change IAM. If the Terraform for the CI roles is applied **by** the pipeline, what stops a PR from widening the deploy role's own trust policy? Where should that Terraform live, and who should apply it?
- `terraform plan` runs code from the PR: provider plugins, `external` data sources, and so on. With that in mind, how "read-only" is the plan role, and what could a PR author read with it?

<details><summary>Hints</summary>

- `sub` claim formats look like `repo:ORG/REPO:ref:refs/heads/main`, `repo:ORG/REPO:pull_request`, and `repo:ORG/REPO:environment:NAME`. Which one does a job get when it declares `environment:`? Which one can a random branch get?
- Compare `StringEquals` and `StringLike` in IAM conditions.
- Terraform's S3 lock is an object named `<state key>.tflock` next to the state file.
- AWS no longer needs a certificate thumbprint for GitHub's OIDC provider.
- Read-only doesn't have to mean the `ReadOnlyAccess` managed policy, but that policy is a reasonable start.

</details>

**Read:** [OpenID Connect (concept)](https://docs.github.com/en/actions/concepts/security/openid-connect) · [OIDC in AWS](https://docs.github.com/en/actions/how-tos/secure-your-work/security-harden-deployments/oidc-in-aws) · [OIDC reference (claims)](https://docs.github.com/en/actions/reference/security/oidc) · [configure-aws-credentials](https://github.com/aws-actions/configure-aws-credentials)

---

## Phase 3: GitHub environments, rules, ownership

**Why.** A GitHub Environment holds settings per environment (variables, secrets) and **protection rules** (who must approve, which branches can deploy). Combined with Phase 2, approval in GitHub becomes a hard requirement in AWS: no approval means no `environment:prod` token, which means no prod credentials.

**Tasks**

- [ ] Decide which environments you need. Plan jobs need to know the account ID but must **not** wait for an approval.
- [ ] Store each account ID on its environment. Should it be a *variable* or a *secret*? Decide and justify.
- [ ] Protect prod: required reviewers (the `platform` team), deploys from `main` only. Keep self-review allowed, since you're solo.
- [ ] Add a ruleset on `main`: pull request required, required status check(s), no force-push, no deletion
- [ ] Add a `CODEOWNERS` file

**Done when:** `git push origin main` directly is rejected, and the environments and their rules show up under Settings → Environments.

**Questions**

- Can a job on a feature branch get QA deploy credentials? Should it? (Companies answer this differently. Know which way you chose and what it costs.)

<details><summary>Hints</summary>

- **Ordering gotcha:** if a workflow references an environment that doesn't exist yet, GitHub creates it automatically, with **no protection**. Create and protect environments *before* the first workflow that uses them.
- A required status check that never runs, for example because the workflow has a `paths:` filter, blocks the PR forever.
- You can't approve your own PR, so set required approvals to 0 for now. Codeowners still get auto-requested.
- Many companies manage these settings as code: the Terraform `github` provider, or `gh api`. Clicking through the UI the first time is fine too.

</details>

**Read:** [Managing environments](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments) · [Deployments & environments reference](https://docs.github.com/en/actions/reference/workflows-and-actions/deployments-and-environments) · [Rulesets](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/about-rulesets) · [Code owners](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/about-code-owners)

---

## Phase 4: First workflow, plan on pull requests

**Why.** Reviewers should see what a change *does* to each environment, not just the code diff.

**Tasks**

- [ ] A workflow triggered by `pull_request` that runs `fmt -check` and `validate`
- [ ] A plan for **both** QA and prod, using the read-only role (a matrix is a good fit)
- [ ] Publish each plan where a reviewer will see it: the job summary or a PR comment
- [ ] Keep the `permissions:` block to the minimum the workflow needs

**Done when:** a PR that only changes `qa.tfvars` (e.g. `node_max_size`) shows a plan for both environments, and only QA has changes.

**Questions**

- Your repo is public. What happens when someone opens a PR **from a fork**: does their workflow get an OIDC token? Find out, because it matters.
- Job logs in a public repo are public. What ends up in them?
- What's the difference between `pull_request` and `pull_request_target`, and why do security write-ups keep warning about the second one?

<details><summary>Hints</summary>

- OIDC needs `id-token: write`.
- `terraform/platform` uses a partial backend config: `init -backend-config="bucket=..."`.
- With `-chdir`, `-var-file` paths are relative to that directory.
- `plan -detailed-exitcode` exits with 0 for no changes, 1 for an error, and 2 when there are changes. Your shell must not treat 2 as a failure.
- `hashicorp/setup-terraform` wraps the `terraform` binary by default; look at `terraform_wrapper`.

</details>

---

## Phase 5: Promotion, QA → approval → prod

**Why.** This is goal #1. The same code reaches the environments **in order**. Prod only changes after QA succeeded **and** a human approved, and the human approves the exact plan that will be applied.

**Tasks**

- [ ] On merge to `main`: QA plan → QA apply (automatic) → prod plan → **wait for approval** → prod apply
- [ ] Write the steps **once** and reuse them for both environments, with a reusable workflow (`workflow_call`) or a composite action. Pick one and know why.
- [ ] Apply **exactly** the plan that was reviewed (save it as an artifact)
- [ ] Prevent two applies to the same environment at once
- [ ] Your first real run creates EKS in both accounts (expect 15–20 minutes each)

**Done when:** after a merge, the QA cluster exists, prod shows *"Waiting for review"*, and once you approve, the prod cluster exists. The repo's *Deployments* page shows the history.

**Questions**

- Two PRs are merged while prod is still waiting for approval. What happens? What *should* happen?
- You approve a prod plan that was made yesterday. What happens, and why is that good?
- QA apply fails. What happens to prod?

<details><summary>Hints</summary>

- In a reusable workflow, `environment:` can be set per job, and expressions can use `inputs`.
- `actions/upload-artifact` / `download-artifact` pass the plan file between jobs.
- Applying a saved plan after state has changed fails with "Saved plan is stale". Good.
- `concurrency:` works at workflow or job level, including on jobs that call a reusable workflow. Note how pending runs replace each other by default, and look up the newer `queue:` option.
- Plan files contain your full config and can contain secret values. **On a public repo, any signed-in GitHub user can download your workflow artifacts**, and short retention doesn't change that. Decide where a saved plan can live safely between jobs (or how to protect it) before you build this.

</details>

**Read:** [Reusing workflows](https://docs.github.com/en/actions/how-tos/reuse-automations/reuse-workflows) · [Concurrency](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-workflow-concurrency) · [Workflow syntax](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax)

---

## Phase 6: Getting to know EKS

**Why.** Goal #2. Understand which parts AWS runs for you, which you run, and how IAM and Kubernetes permissions connect.

**How companies do it:** many new clusters now use **EKS Auto Mode**, where AWS also runs the nodes, core add-ons, load balancing and autoscaling. This lab uses a managed node group with explicit add-ons so you can see each part. Auto Mode is what you'd weigh against it at work.

**Tasks**

- [ ] Get `kubectl` access: run the `kubeconfig_command` output with your SSO profile. Your SSO admin role is already a cluster admin.
- [ ] Give your CI roles cluster access: add them to `cluster_admin_role_names` / `cluster_viewer_role_names` in the tfvars, and ship it **through your pipeline**
- [ ] Explore:
  - [ ] `kubectl get nodes -o wide`: which subnets and AZs are the nodes in?
  - [ ] `kubectl get pods -A -o wide`: compare pod IPs with the VPC CIDR. Then find the ENIs in the EC2 console.
  - [ ] `kubectl -n kube-system get ds,deploy`: map each one to an EKS add-on
  - [ ] `aws eks list-access-entries --cluster-name ...`
- [ ] Break it on purpose: scale a deployment until pods go `Pending`, then explain why

**Questions**

- Where does the control plane run? What's in *your* VPC?
- Why are the private subnets /20 while the public ones are /24?
- How many pods fit on a t3.medium, and what sets that limit?
- What's the difference between an access entry, an access policy and Kubernetes RBAC?
- You gave CI cluster-admin. What's the narrowest access an app deploy actually needs, and how would you grant only that?

**Read:** [EKS best practices](https://docs.aws.amazon.com/eks/latest/best-practices/introduction.html) · [Access entries](https://docs.aws.amazon.com/eks/latest/userguide/access-entries.html)

---

## Phase 7: Delivering an app

> Ask Claude for the demo app (code + Dockerfile) when you get here.

**Why.** This brings goals #1 and #2 together. Companies build an image **once** and promote that same artifact. They never rebuild for prod.

**How companies do it:** there are two common deploy models.

- **Push** (what you'll build): the CI job gets cluster credentials and runs `helm`/`kubectl`. It's common, especially at smaller companies, and it teaches you the most about Actions.
- **Pull / GitOps**: CI only builds and pushes, then commits the new image digest to a deploy repo or folder. Argo CD or Flux, running *inside* the cluster, applies it. CI never holds cluster credentials. Many EKS shops use this. It's a stretch item in Phase 9.

**Tasks**

- [ ] Install the **AWS Load Balancer Controller** in each cluster, with AWS permissions through **EKS Pod Identity**: an IAM role plus an association to the controller's service account. Don't add permissions to the node role, and don't use keys.
- [ ] Decide who installs cluster add-ons: Terraform (helm provider), your pipeline, or GitOps (e.g. Argo CD). Write down the trade-offs.
- [ ] App workflow: build → push to QA ECR (tag = git SHA) → deploy to QA → smoke test → copy the **same digest** to prod ECR → approval → deploy to prod
- [ ] Expose the app through an Ingress, which gives you an internet-facing ALB
- [ ] Keep infra and app pipelines from triggering each other unnecessarily

**Done when:** the app answers on its ALB URL in both environments, and the image digest running in prod is identical to the one in QA.

**Questions**

- Why copy the image into prod's registry instead of letting prod pull from QA's? Many companies use a third option: one central registry in a dedicated artifacts account. What are its trade-offs?
- A bad version reaches prod. How do you roll back, how long does it take, and does the rollback go through the approval gate?
- How does the controller pod actually get AWS credentials? Look at the env vars injected into it.
- The ECR repos are `IMMUTABLE`. What does that protect against?

<details><summary>Hints</summary>

- The controller's IAM policy JSON is published in its GitHub repo (`docs/install/iam_policy.json`). Pin it to the controller version you install.
- A Pod Identity association needs a namespace and a service account name.
- Tools for copying images between registries: `crane copy`, `skopeo copy`, `docker buildx imagetools create`. Your prod job needs read access to QA's registry. Which side grants it?
- Public subnets are already tagged `kubernetes.io/role/elb`.

</details>

**Read:** [AWS Load Balancer Controller](https://kubernetes-sigs.github.io/aws-load-balancer-controller/latest/) · [EKS Pod Identity](https://docs.aws.amazon.com/eks/latest/userguide/pod-identities.html)

---

## Phase 8: Cognito for external users

**Why.** Goal #3. Your staff log in with IAM Identity Center. **Customers** need sign-up, password reset, MFA and social login. That's Cognito user pools. Letting the load balancer handle login means the app never handles passwords.

**How companies do it:** ALB authentication suits browser apps. APIs and mobile clients can't follow its login redirect, so they send a bearer token, and the API (or an API gateway) validates the JWT itself. Most real products end up with both. The stretch item below covers the second.

**Tasks**

- [ ] DNS and TLS: a hostname for each environment, with an ACM certificate. *Stretch:* the domain lives in one account and subdomains are delegated to the QA and prod accounts.
- [ ] One user pool **per environment**
- [ ] An app client and a managed login domain. The callback URL is `https://<your host>/oauth2/idpresponse`.
- [ ] The ALB authenticates users through Ingress annotations (`auth-type: cognito`)
- [ ] The app reads the user from the headers the ALB adds, and **verifies** the signed token (the app code is provided)
- [ ] Self sign-up with email verification, plus an `admins` group that unlocks an admin page

**Done when:** an anonymous visitor is sent to the login page, can sign up, and then sees their own email; admins see the admin page; and a QA user **cannot** log into prod.

**Questions**

- ID token vs access token: what's in each, and who should use which?
- The ALB requires the app client to have a client secret. Where does that secret live, and who can read it?
- Why separate user pools per environment instead of one shared pool?

**Stretch:** Google as a social identity provider · MFA · custom branding on the managed login page · an API protected by a JWT authorizer

**Read:** [User pools](https://docs.aws.amazon.com/cognito/latest/developerguide/cognito-user-pools.html) · [Managed login](https://docs.aws.amazon.com/cognito/latest/developerguide/cognito-user-pools-managed-login.html) · [ALB authentication](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/listener-authenticate-users.html) · [Controller annotations](https://kubernetes-sigs.github.io/aws-load-balancer-controller/latest/guide/ingress/annotations/)

---

## Phase 9: Hardening (stretch)

Things you'll see in mature companies:

- [ ] Pin third-party actions to commit SHAs, and let Dependabot bump them
- [ ] Narrow the deploy role (custom policy or permissions boundary) instead of admin
- [ ] Scheduled drift detection: a nightly plan that opens an issue when something changed outside Terraform
- [ ] Customize the OIDC `sub` claim to include immutable repo/owner IDs. Why do names alone carry a risk?
- [ ] A wait timer on prod, and "prevent self-review" once a second person exists
- [ ] Per-PR preview environments (a namespace per PR in QA, deleted on close)
- [ ] A private-only EKS endpoint with self-hosted runners inside the VPC
- [ ] Node autoscaling with Karpenter
- [ ] GitOps: move app deploys to Argo CD or Flux, so CI no longer needs cluster credentials
- [ ] Namespace-scoped CI access to the cluster instead of cluster-admin
- [ ] Supply chain: sign images or add build attestations (and an SBOM), and only let verified images run in prod
- [ ] IaC scanning on PRs (`tflint`, `trivy config` or `checkov`) as a required check
- [ ] Organization guardrails: SCPs that, for example, deny other regions or deny disabling CloudTrail in the workload accounts
- [ ] Observability: control-plane logs are only a start. Add container logs and metrics (CloudWatch Container Insights or Prometheus + Grafana) and an alert

**Read:** [Secure use of Actions](https://docs.github.com/en/actions/reference/security/secure-use)

---

## Teardown

1. **Delete Kubernetes Ingresses and `LoadBalancer` Services first.** The ALBs the controller created aren't in Terraform state, and they'll block the VPC from being destroyed.
2. Destroy the platform in each account, either locally with your SSO profile or with a destroy workflow you write:

   ```sh
   cd terraform/platform
   AWS_PROFILE=lab-qa terraform init -reconfigure -backend-config="bucket=lab-k8s-tfstate-<qa id>"
   AWS_PROFILE=lab-qa terraform destroy -var-file=qa.tfvars
   ```

3. Delete Cognito, DNS and anything else you created yourself.
4. The state buckets have `prevent_destroy`. Remove that setting and empty the buckets (all versions) only when you're completely done.
