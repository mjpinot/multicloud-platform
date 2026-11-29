# Ansible Hybrid & Edge Node Hardening

Hybrid on-premises K3s edge nodes (`192.168.100.0/24`) and custom EKS launch templates are hardened with **CIS Benchmark Level 1 for Server** controls using Ansible under `ansible/`.

---

## Execution Settings (`ansible/ansible.cfg`)

| Setting | Value | Rationale |
|---|---|---|
| `inventory` | `inventory/hosts.yaml` | Generated from Terraform outputs post-provision |
| `host_key_checking` | `true` | Enforces pinned `known_hosts` via bastion role; never disabled in prod |
| `forks` | `10` | Balanced parallel execution across edge fleet |
| `timeout` | `30` | Connection timeout in seconds |
| `pipelining` | `true` | Reduces SSH round-trips with `ControlMaster=auto` (`ControlPersist=120s`) |
| `callbacks_enabled` | `profile_tasks, timer` | Surfaces slow tasks during hardening runs |

---

## Playbook Architecture (`playbooks/harden-edge-nodes.yaml`)

Targets host groups `edge, onprem` with `become: true` across three sequential roles:

1. **`os-hardening`**: Applies CIS Level 1 packages, auditd rules, kernel sysctls, module blacklists, password quality, SSH config, fail2ban, and umask. Flushes handlers immediately before verification.
2. **`bastion`**: Configures jump-host access and pins SSH host keys *(referenced role — add under `ansible/roles/bastion/` for your environment)*.
3. **`validate`**: Independently asserts that hardening controls are active on the target host (catches silent failures or configuration drift).

---

## CIS Level 1 Controls Matrix (`roles/os-hardening`)

| CIS Benchmark | Control | Implementation |
|---|---|---|
| **CIS 1.6.2** | Full ASLR enabled | `kernel.randomize_va_space = 2` in `/etc/sysctl.d/99-hardening.conf` |
| **CIS 3.x** | Network stack & filesystem hardening | `rp_filter=1`, `accept_source_route=0`, `log_martians=1`, `tcp_syncookies=1`, `protected_hardlinks=1`, `protected_symlinks=1`, `ip_forward=1` *(required for K8s pod routing)* |
| **CIS 3.5.x** | Disable unused/risky kernel modules | Persistently blacklists `cramfs`, `squashfs`, `udf`, `dccp`, `sctp`, `rds`, `tipc` |
| **CIS 4.1.1 / 4.1.x** | System auditing | Installs `audit`, deploys `/etc/audit/rules.d/hardening.rules` (`0640`), reloads via `augenrules --load` |
| **CIS 5.2.x / 5.2.10** | Hardened SSH daemon | Templates `/etc/ssh/sshd_config.d/hardening.conf` (`0600`) validated with `sshd -T -f %s`, enforces `PermitRootLogin no`, installs `fail2ban` |
| **CIS 5.4.x** | Password complexity (`pwquality`) | `minlen = 14`, `minclass = 4`, `maxrepeat = 3`, `reject_username = 1` |
| **CIS 5.4.5** | Default file creation mask | Sets `umask 027` in `/etc/profile` |

---

## Post-Provision Validation (`roles/validate`)

Running Ansible is insufficient without verifying runtime state. The `validate` role fails the playbook if any of the following assertions fail:

1. `systemd` reports `auditd.ActiveState == "active"`.
2. Effective `sshd -T` output contains `permitrootlogin no`.
3. `ansible.posix.sysctl` check-mode confirms `net.ipv4.conf.all.rp_filter` and `kernel.randomize_va_space` are applied.

> Audit Note: In `ansible/roles/validate/tasks/main.yaml`, the sysctl check loop compares both `rp_filter` and `kernel.randomize_va_space` against `value: "1"`, whereas `os-hardening` sets `kernel.randomize_va_space` to `"2"`. Update the validation task to pass per-item expected values (`rp_filter: "1"`, `randomize_va_space: "2"`) so validation passes cleanly.
