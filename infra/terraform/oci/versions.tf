terraform {
  required_version = ">= 1.6"

  required_providers {
    oci = {
      source  = "oracle/oci"
      version = "~> 10.1"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.9"
    }
  }

  # State is local by default. For a team, keep it in OCI Object Storage through its
  # S3-compatible API (backend "s3" with a custom endpoint); see README.md.
}

# Credentials come from ~/.oci/config (`oci setup config`), never from this repository.
provider "oci" {
  region              = var.region
  config_file_profile = var.oci_profile
}
