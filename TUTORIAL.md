# EKS multi-account lab

A bare-bones, hands-on lab, ordered by what matters most:

1. **GitHub Actions managing QA and prod**, each in its own AWS account
2. **Kubernetes on AWS** (EKS)
3. **Cognito** for external (customer) users

## How to use this tutorial

Each phase has **Tasks** (tick them off), **Done when** (a check that proves it works) and **Hints** (collapsed; try first). The [Extras](#extras-once-the-basics-work) section at the end lists what real companies add on top. Skip it until everything else works.

| Provided | You build |
|---|---|
| `terraform/bootstrap/`: state bucket per account | One CI role per account (OIDC) |
| `terraform/platform/`: VPC, EKS, ECR | GitHub environments `qa` + `prod` |
| The demo app (ask for it in Phase 6) | The workflows, app deploy, Cognito |

## The target picture

```mermaid
flowchart LR
  gh[GitHub Actions] -->|env: qa| qa[QA account role] --> qaEks[EKS QA]
  gh -->|env: prod<br/>after approval| prod[Prod account role] --> prodEks[EKS prod]
  user[External user] --> alb[ALB + Cognito login] --> prodEks
```

```
PR opened ──► terraform plan (QA)
merge     ──► apply QA ──► [you approve] ──► apply prod
```

**Cost** (always-on, us-east-1): roughly $5–6/day for QA and $8–9/day for prod. Each load balancer adds about $16/mo. See [Teardown](#teardown).

---

## Phase 0: Prerequisites

- [ ] Tools: `terraform` ≥ 1.10, `aws` CLI v2, `kubectl`, `helm`, `docker`, and the GitHub CLI (`sudo pacman -S github-cli`, then `gh auth login`)
- [ ] Add SSO profiles to `~/.aws/config`:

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

- [x] Create a free GitHub Organization with a **public** repo
- [ ] Have a domain you control ready for Phase 7. Cognito login on a load balancer needs HTTPS, so you'll need a certificate.

**Done when:** `aws sts get-caller-identity --profile lab-qa` and `--profile lab-prod` each return the account you expect.

---

## Phase 1: Terraform state (provided)

Terraform records what it created in a *state* file. Teams keep it in a shared, versioned bucket, never on a laptop, and each account has its own.

- [x] `terraform/bootstrap/qa`: `terraform init` → `terraform apply`
- [x] Follow the steps in `terraform/bootstrap/qa/backend.tf` to move its state into the new bucket
- [x] Do the same for `prod`
- [x] Commit the uncommented `backend.tf` files

---

## Phase 2: Let AWS trust GitHub (OIDC)

**Why.** Instead of storing AWS keys in GitHub, each job gets a short-lived token from GitHub, and AWS swaps it for temporary credentials. AWS only does that if the token matches the role's **trust policy**.

**Tasks**, in **each** account (QA and prod):

- [x] Create an IAM OIDC identity provider for `token.actions.githubusercontent.com` (audience `sts.amazonaws.com`)
- [x] Create **one** IAM role for GitHub Actions, with `AdministratorAccess` for this lab
- [x] Its trust policy only accepts tokens from **your repo** running in **that account's GitHub environment** (`qa` or `prod`)

**Done when:** you can explain why a workflow on a random branch can't get prod credentials.

<details><summary>Hints</summary>

- The trust policy checks two claims: `aud` (always `sts.amazonaws.com`) and `sub`.
- When a job declares `environment: prod`, its `sub` is `repo:<ORG>/<REPO>:environment:prod`.
- Give the role the same name in both accounts. Your workflow then only needs the account ID to build the role ARN.
- Write it in Terraform (e.g. extend `terraform/bootstrap/`) or click through the IAM console. Both are fine.

</details>

**Read:** [OIDC in AWS](https://docs.github.com/en/actions/how-tos/secure-your-work/security-harden-deployments/oidc-in-aws) · [configure-aws-credentials](https://github.com/aws-actions/configure-aws-credentials)

---

## Phase 3: GitHub environments

**Why.** A GitHub Environment holds per-environment settings and **protection rules**. Prod's rule, "someone must approve", means a job can't get a prod token until you approve it. And without that token, AWS won't give it prod credentials.

- [x] Create the environments `qa` and `prod` (Settings → Environments)
- [x] Add a variable `AWS_ACCOUNT_ID` to each one, with that environment's account ID
- [x] On `prod`, add yourself as a **required reviewer**

**Done when:** both environments exist and `prod` shows a required reviewer.

<details><summary>Hint</summary>

Create the environments **before** your first workflow uses them. If a workflow mentions an environment that doesn't exist, GitHub creates it automatically, with no protection.

</details>

**Read:** [Managing environments](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments)

---

## Phase 4: The pipeline

**Why.** This is the heart of goal #1: the same code goes to QA first, then to prod after you approve it.

- [x] **On pull request:** run `terraform plan` against QA
- [x] **On merge to `main`:** `terraform apply` to QA, then `terraform apply` to prod. The prod job runs in the `prod` environment, so it waits for your approval.
- [x] Merge a first PR. This creates EKS in both accounts (about 15–20 minutes each).

**Done when:** after a merge, QA applies by itself, prod shows *"Waiting for review"*, and once you approve, prod applies.

<details><summary>Hints</summary>

- The workflow needs `permissions: id-token: write` to request the OIDC token.
- Each job sets `environment: qa` or `environment: prod`, and builds the role ARN from `${{ vars.AWS_ACCOUNT_ID }}`.
- `terraform/platform` takes the bucket at init time: `terraform init -backend-config="bucket=lab-k8s-tfstate-<account id>"`
- Choose the environment's settings with `-var-file=qa.tfvars` or `-var-file=prod.tfvars`.
- `needs: <qa job>` makes prod wait for QA to succeed.

</details>

**Read:** [Workflow syntax](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax)

---

## Phase 5: Getting to know EKS

**Why.** Goal #2: see which parts AWS runs for you and which parts are yours.

- [x] Run the `kubeconfig_command` Terraform output with your SSO profile. Your SSO admin role already has cluster access.
- [x] Give your CI role cluster access: set `cluster_admin_role_names = ["<your role name>"]` in both tfvars files and ship it through the pipeline
- [x] Look around:
  - `kubectl get nodes -o wide`: which subnets and AZs are the nodes in?
  - `kubectl get pods -A -o wide`: pod IPs come from your VPC. Why?
  - `kubectl -n kube-system get pods`: what is each one for?

**Done when:** you can explain what runs in AWS's account (the control plane) and what runs in yours (nodes and pods).

**Read:** [EKS best practices](https://docs.aws.amazon.com/eks/latest/best-practices/introduction.html)

---

## Phase 6: Deploy an app

> Ask Claude for the demo app (code + Dockerfile) when you get here.

- [ ] Install the **AWS Load Balancer Controller** in both clusters. It turns a Kubernetes Ingress into an AWS ALB.
- [ ] Add an app workflow: build the image **once**, push it to QA's ECR (tag = git SHA), deploy to QA, then deploy the **same image** to prod after approval
- [ ] Expose the app with an Ingress

**Done when:** the app answers on its ALB address in both environments, running the same image tag.

<details><summary>Hints</summary>

- The controller needs AWS permissions. EKS Pod Identity gives them to its pod: an IAM role plus an association to the controller's service account. The IAM policy JSON is in the controller's GitHub repo (`docs/install/iam_policy.json`).
- The simplest way to run the same image in prod is to let the prod cluster pull from QA's ECR. That takes a repository policy on QA's repo allowing the prod account to pull.

</details>

**Read:** [AWS Load Balancer Controller](https://kubernetes-sigs.github.io/aws-load-balancer-controller/latest/) · [EKS Pod Identity](https://docs.aws.amazon.com/eks/latest/userguide/pod-identities.html)

---

## Phase 7: Cognito for external users

**Why.** Goal #3. Staff log in with IAM Identity Center; **customers** sign up through a Cognito user pool. With the load balancer handling login, the app never sees passwords.

- [ ] Get an HTTPS certificate (ACM) for a hostname in each environment
- [ ] Create a Cognito user pool **per environment**, with an app client and a managed login domain
- [ ] Turn on login at the ALB with Ingress annotations (`auth-type: cognito`)
- [ ] The app shows who's logged in (the app code is provided)

**Done when:** a visitor is sent to the login page, can sign up, and then sees their email. A QA user can't log into prod.

<details><summary>Hints</summary>

- The callback URL to register in Cognito is `https://<your host>/oauth2/idpresponse`.
- The ALB requires the app client to have a client secret.

</details>

**Read:** [Managed login](https://docs.aws.amazon.com/cognito/latest/developerguide/cognito-user-pools-managed-login.html) · [ALB authentication](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/listener-authenticate-users.html) · [Controller annotations](https://kubernetes-sigs.github.io/aws-load-balancer-controller/latest/guide/ingress/annotations/)

---

## Extras (once the basics work)

What real companies add on top, roughly from most to least useful:

- [ ] **A prod plan in PRs**, using a separate read-only role, so reviewers see prod changes before merging
- [ ] **Apply the reviewed plan:** save it as an artifact, approve, then apply exactly that file
- [ ] **Branch protection:** a ruleset on `main` requiring a PR and passing checks
- [ ] **No copy-paste:** one reusable workflow (`workflow_call`) shared by QA and prod
- [ ] **One deploy at a time:** `concurrency:` per environment
- [ ] **CODEOWNERS** and deploy approvals by a team instead of a person
- [ ] **Pin actions to commit SHAs**, and let Dependabot update them
- [ ] **A narrower deploy role** instead of admin
- [ ] **Copy images into prod's own ECR** instead of pulling from QA

---

## Teardown

1. **Delete the apps first.** The ALBs they created aren't in Terraform state, and they'll block the VPC from being deleted. Argo CD would recreate a deleted Gateway, so delete its root Application instead. That removes every app and the shared Gateway, and with it the ALB, while Argo CD and the Load Balancer Controller are still running:

   ```sh
   kubectl -n argocd delete application root   # waits until everything under it is gone
   ```

2. Destroy the platform in each account:

   ```sh
   cd terraform/platform
   AWS_PROFILE=lab-qa terraform init -reconfigure -backend-config="bucket=lab-k8s-tfstate-<qa id>"
   AWS_PROFILE=lab-qa terraform destroy -var-file=qa.tfvars
   ```

3. Delete Cognito, the certificates and DNS records.
4. The state buckets have `prevent_destroy`. Remove that setting and empty the buckets only when you're completely done.
