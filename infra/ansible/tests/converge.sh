#!/usr/bin/env bash
# Runs the whole playbook (base, docker, relay) against a CentOS Stream 9 container twice.
# Pass: the first run deploys the relay and its health check answers through Caddy, the second run
# reports changed=0 (idempotent), Docker works, and the firewall and sshd are hardened.
# The relay role deploys this repository's current commit (HEAD; uncommitted changes are not in it)
# from a bare copy inside the container, with relay_host=localhost and Caddy's local certificate.
# Usage: infra/ansible/tests/converge.sh   (needs Docker; the container runs privileged so
# systemd, firewalld and dockerd work inside it; Docker's data dirs are volumes because overlayfs
# cannot sit on the container's own overlay root)
set -euo pipefail
cd "$(dirname "$0")/.."
name=mdk-ansible-test
run() { echo "+ $*" >&2; "$@"; }

cleanup() { docker rm -f -v "$name" >/dev/null 2>&1 || true; }
trap cleanup EXIT
cleanup

run docker build -t mdk-ansible-test:stream9 -f tests/Containerfile tests
run docker run -d --name "$name" --privileged --cgroupns=host \
  -v /sys/fs/cgroup:/sys/fs/cgroup:rw --tmpfs /run --tmpfs /tmp \
  -v /var/lib/docker -v /var/lib/containerd \
  mdk-ansible-test:stream9
for _ in $(seq 30); do
  state=$(docker exec "$name" systemctl is-system-running 2>/dev/null || true)
  [[ $state == running || $state == degraded ]] && break
  sleep 1
done

# The relay role clones the repository as the deploy user. Give it this commit as a bare repository.
# safe.directory: the copy is owned by root, and git refuses to read another user's repository.
repo_root=$(git rev-parse --show-toplevel)
commit=$(git -C "$repo_root" rev-parse HEAD)
bare=$(mktemp -d)/moyasar-devkit.git
run git clone --quiet --bare "$repo_root" "$bare"
run docker cp "$bare" "$name:/srv/moyasar-devkit.git"
run docker exec "$name" sh -c 'chmod -R a+rX /srv/moyasar-devkit.git && printf "[safe]\n\tdirectory = *\n" >> /etc/gitconfig'
rm -rf "$(dirname "$bare")"

playbook=(ansible-playbook -i tests/inventory.ini site.yml
  -e relay_host=localhost -e relay_repo=/srv/moyasar-devkit.git -e "relay_version=$commit"
  -e relay_monitoring=false -e relay_health_validate_certs=false
  -e '{"deploy_user_ssh_keys": ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMockKeyForCiOnly0000000000000000000000 ci"]}')

run "${playbook[@]}"
second=$(run "${playbook[@]}" | tee /dev/stderr)
grep -Eq 'changed=0 +unreachable=0 +failed=0' <<<"$second" \
  || { echo "FAIL: second run changed something (not idempotent)"; exit 1; }

run docker exec "$name" docker run --rm hello-world | grep -q "Hello from Docker"
services=" $(docker exec "$name" firewall-cmd --list-services 2>&1) "
echo "firewalld services:$services" >&2
for svc in ssh http https; do
  [[ $services == *" $svc "* ]] || { echo "FAIL: firewalld does not allow $svc"; exit 1; }
done
[[ $services != *" cockpit "* ]] || { echo "FAIL: cockpit is still open"; exit 1; }
run docker exec "$name" sshd -T | grep -qx "permitrootlogin no"
run docker exec "$name" sshd -T | grep -qx "passwordauthentication no"
run docker exec "$name" curl -kfsS -o /dev/null -w "relay /up through Caddy: %{http_code}\n" https://localhost/up
echo "PASS: deployed, idempotent, relay healthy, Docker runs, firewall and sshd hardened"
