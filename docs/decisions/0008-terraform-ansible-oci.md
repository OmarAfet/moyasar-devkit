# 8. Terraform for Oracle Cloud and Ansible for RHEL 9 hosts

Date: 2026-12-30. Status: accepted.

## Context
The relay needs one always-on Linux VM with a public IP. Oracle Cloud Always Free gives an A1
VM in Riyadh at no cost, but sign-up needs a card, so the live relay runs on Render's free plan
(ADR 0001, `render.yaml`). Manual console clicks cannot be reviewed, repeated or tested.
Moyasar's infrastructure posting names Oracle Cloud, Terraform, Ansible, CentOS, VPCs,
Docker and Prometheus.

## Decision
- Terraform creates the network and the VM (`infra/terraform/oci`); Ansible configures the OS and
  deploys (`infra/ansible`). Terraform writes the Ansible inventory, so the hand-off is one file.
- Oracle Linux 9, because OCI has no CentOS platform image. The playbook targets the RHEL 9
  family and is tested on CentOS Stream 9.
- A security list (not network security groups): one VM, one subnet, fewer objects.
- Without a tenancy, tests run on a mocked provider (`terraform test`) and on a systemd container
  (`tests/converge.sh`).

## Consequences
- The Terraform is unproven against the real OCI API until someone applies it; the README says so.
- The container test cannot prove sshd works over a real network or that OCI's image has the
  same defaults; it proves the playbook's logic, idempotence and the end state of the host.
- Render stays the live path; moving to OCI is `terraform apply` plus one playbook run.
