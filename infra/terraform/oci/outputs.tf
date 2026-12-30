output "public_ip" {
  description = "Point the DNS name (e.g. a duckdns.org subdomain) at this address."
  value       = oci_core_instance.relay.public_ip
}

output "ssh" {
  description = "Log in as the default Oracle Linux user."
  value       = "ssh opc@${oci_core_instance.relay.public_ip}"
}

# Hands the new host to Ansible: infra/ansible/inventory/oci.ini.
resource "local_file" "ansible_inventory" {
  filename        = "${path.module}/../../ansible/inventory/oci.ini"
  file_permission = "0644"
  content         = <<-INI
    # Written by infra/terraform/oci. Do not edit by hand.
    [relay]
    ${oci_core_instance.relay.public_ip} ansible_user=opc
  INI
}
