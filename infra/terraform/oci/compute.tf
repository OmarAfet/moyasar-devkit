data "oci_identity_availability_domains" "all" {
  compartment_id = var.compartment_ocid
}

# Newest Oracle Linux 9 image for Arm (A1). OCI has no CentOS platform image; Oracle Linux 9 is
# binary-compatible with RHEL 9 and CentOS Stream 9, which the Ansible playbook targets.
data "oci_core_images" "ol9_arm" {
  compartment_id           = var.compartment_ocid
  operating_system         = "Oracle Linux"
  operating_system_version = "9"
  shape                    = "VM.Standard.A1.Flex"
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"
}

resource "oci_core_instance" "relay" {
  compartment_id      = var.compartment_ocid
  availability_domain = data.oci_identity_availability_domains.all.availability_domains[0].name
  display_name        = var.name
  shape               = "VM.Standard.A1.Flex"

  shape_config {
    ocpus         = var.ocpus
    memory_in_gbs = var.memory_gbs
  }

  source_details {
    source_type             = "image"
    source_id               = data.oci_core_images.ol9_arm.images[0].id
    boot_volume_size_in_gbs = var.boot_volume_gbs
  }

  create_vnic_details {
    subnet_id        = oci_core_subnet.public.id
    assign_public_ip = true
    hostname_label   = "relay"
  }

  metadata = {
    ssh_authorized_keys = var.ssh_public_key
  }

  # Legacy IMDSv1 off: only the v2 metadata endpoint (needs a header) answers.
  instance_options {
    are_legacy_imds_endpoints_disabled = true
  }

  lifecycle {
    # Stay inside Always Free (zero-cost rule for this project).
    precondition {
      condition     = var.ocpus <= 2 && var.memory_gbs <= 12 && var.boot_volume_gbs <= 200
      error_message = "This size is outside Always Free (A1: 2 OCPU, 12 GB, 200 GB storage in total)."
    }
    # A newer image must not replace a running server; rebuild on purpose instead.
    ignore_changes = [source_details[0].source_id]
  }
}
