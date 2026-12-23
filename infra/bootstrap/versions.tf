terraform {
  # S3 native state locking (use_lockfile) needs Terraform >= 1.10.
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Bootstrap keeps LOCAL state on purpose (it creates the remote state bucket).
  # terraform.tfstate here is git-ignored. Back it up somewhere private.
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      project    = var.project
      managed_by = "terraform"
      layer      = "bootstrap"
    }
  }
}
