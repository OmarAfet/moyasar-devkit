variable "region" {
  description = "OCI region. me-riyadh-1 keeps data in Saudi Arabia; me-jeddah-1 is the other Saudi region."
  type        = string
  default     = "me-riyadh-1"
}

variable "oci_profile" {
  description = "Profile name in ~/.oci/config."
  type        = string
  default     = "DEFAULT"
}

variable "compartment_ocid" {
  description = "Compartment for every resource (the tenancy OCID uses the root compartment)."
  type        = string
}

variable "ssh_public_key" {
  description = "Public key for the opc user, e.g. file(\"~/.ssh/id_ed25519.pub\")."
  type        = string
}

variable "admin_cidr" {
  description = "Only this CIDR may reach SSH (port 22), e.g. your public IP with /32."
  type        = string

  validation {
    condition     = can(cidrhost(var.admin_cidr, 0)) && var.admin_cidr != "0.0.0.0/0"
    error_message = "admin_cidr must be a valid CIDR and must not open SSH to the whole internet."
  }
}

variable "vcn_cidr" {
  description = "Address space of the VCN."
  type        = string
  default     = "10.20.0.0/16"
}

variable "ocpus" {
  description = "A1 OCPUs. Always Free allows 2 in total per tenancy (since about 2026-06)."
  type        = number
  default     = 1
}

variable "memory_gbs" {
  description = "A1 memory in GB. Always Free allows 12 in total per tenancy."
  type        = number
  default     = 6
}

variable "boot_volume_gbs" {
  description = "Boot volume size. Always Free includes 200 GB of block storage in total."
  type        = number
  default     = 50
}

variable "name" {
  description = "Prefix for resource names."
  type        = string
  default     = "mdk-relay"
}
