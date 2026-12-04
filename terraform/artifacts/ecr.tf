resource "aws_ecr_repository" "this" {
  for_each = toset(var.ecr_repositories)

  name                 = each.key
  image_tag_mutability = "IMMUTABLE" # a tag can never be re-pointed to a different image

  # Every environment depends on this registry, so `destroy` must not silently
  # delete images that prod is running. Empty the repo by hand first if you mean it.
  force_delete = false

  image_scanning_configuration {
    scan_on_push = true
  }
}

# --- Who can pull ------------------------------------------------------------
# Cross-account access needs both sides to agree:
#   - here: the repository policy trusts the QA and prod accounts
#   - there: the EKS node role has AmazonEC2ContainerRegistryReadOnly (platform/eks.tf)
# Pushing is not granted here. Give the role your CI uses to push its own
# permissions in this account.

data "aws_iam_policy_document" "pull" {
  statement {
    sid = "PullFromWorkloadAccounts"
    principals {
      type        = "AWS"
      identifiers = [for id in var.pull_account_ids : "arn:aws:iam::${id}:root"]
    }
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
    ]
  }
}

resource "aws_ecr_repository_policy" "this" {
  for_each = aws_ecr_repository.this

  repository = each.value.name
  policy     = data.aws_iam_policy_document.pull.json
}

# --- Cleanup -----------------------------------------------------------------
# A rule claims the images it matches, and lower-priority rules can't expire
# them. So release images (v*) are protected from the per-commit cleanup, even
# when they also carry a commit-SHA tag.

resource "aws_ecr_lifecycle_policy" "this" {
  for_each = aws_ecr_repository.this

  repository = each.value.name
  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Keep the last 50 releases"
        selection = {
          tagStatus      = "tagged"
          tagPatternList = ["${var.release_tag_prefix}*"]
          countType      = "imageCountMoreThan"
          countNumber    = 50
        }
        action = { type = "expire" }
      },
      {
        rulePriority = 2
        description  = "Keep the last 30 other images (per-commit builds)"
        selection = {
          tagStatus   = "any"
          countType   = "imageCountMoreThan"
          countNumber = 30
        }
        action = { type = "expire" }
      },
    ]
  })
}
