# terraform test   (no OCI account needed: the provider is mocked, so these check the
# configuration's own logic: firewall rules, Always Free guard, input validation.)

mock_provider "oci" {
  mock_data "oci_identity_availability_domains" {
    defaults = {
      availability_domains = [{ name = "XXXX:ME-RIYADH-1-AD-1" }]
    }
  }
  mock_data "oci_core_images" {
    defaults = {
      images = [{ id = "ocid1.image.oc1.me-riyadh-1.mock" }]
    }
  }
}

mock_provider "local" {}

variables {
  compartment_ocid = "ocid1.tenancy.oc1..mock"
  ssh_public_key   = "ssh-ed25519 AAAAmock test@ci"
  admin_cidr       = "203.0.113.10/32"
}

run "ssh_is_limited_to_the_admin_address" {
  command = plan

  assert {
    condition = alltrue([
      for rule in oci_core_security_list.public.ingress_security_rules :
      rule.source == var.admin_cidr if try(rule.tcp_options[0].min, 0) == 22
    ])
    error_message = "Port 22 must be open to admin_cidr only."
  }

  assert {
    condition = toset([
      for rule in oci_core_security_list.public.ingress_security_rules :
      try(rule.tcp_options[0].min, 0) if rule.source == "0.0.0.0/0" && rule.protocol == "6"
    ]) == toset([80, 443])
    error_message = "Only ports 80 and 443 may be open to the internet."
  }
}

run "uses_the_newest_oracle_linux_9_arm_image_in_riyadh" {
  command = plan

  assert {
    condition     = oci_core_instance.relay.source_details[0].source_id == "ocid1.image.oc1.me-riyadh-1.mock"
    error_message = "The instance must boot the image the data source selected."
  }

  assert {
    condition     = oci_core_instance.relay.shape == "VM.Standard.A1.Flex" && var.region == "me-riyadh-1"
    error_message = "Default must be an A1 VM in Riyadh."
  }

  assert {
    condition     = oci_core_instance.relay.instance_options[0].are_legacy_imds_endpoints_disabled
    error_message = "IMDSv1 must be disabled."
  }
}

run "refuses_a_size_outside_always_free" {
  command = plan

  variables {
    ocpus      = 4
    memory_gbs = 24
  }

  expect_failures = [oci_core_instance.relay]
}

run "refuses_ssh_open_to_the_internet" {
  command = plan

  variables {
    admin_cidr = "0.0.0.0/0"
  }

  expect_failures = [var.admin_cidr]
}

run "writes_the_ansible_inventory" {
  command = apply

  assert {
    condition     = strcontains(local_file.ansible_inventory.content, "[relay]")
    error_message = "The inventory must define the relay group."
  }
}
