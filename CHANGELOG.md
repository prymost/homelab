I will record changes to this file just so i don't need to look at commit history every time

# Changelog
2027-01-02:
- Deployed `generic-device-plugin` (`DaemonSet` in `kube-system`) pinned to `homelab1` to expose ZBT-2 (`/dev/ttyZBT2`) and `/dev/net/tun` without `privileged: true`, paired with a default-deny `NetworkPolicy`.
- Deployed `ownbee/hass-otbr-docker:v0.5.0` (`Deployment/otbr-agent` in `home-assistant`) on `homelab1` (`hostNetwork: true`) with NFS storage (`otbr-data`), `FIREWALL=1`, `NAT64=0`, and REST API on port `8081` (web UI port `8080` closed) for local Matter-over-Thread. Allowed `home-assistant` egress to `192.168.50.119:8081`, added path-scoped Trivy suppressions for `sandbox/otbr-agent/deployment.yaml`, and added device plugin, OTBR readiness, storage, and in-pod egress checks to `scripts/verify-cluster.sh`.

2026-12-18:
- Moved OTBR host preparation into a dedicated `otbr_prep` Ansible role scoped strictly to `k3s_master` (`homelab1`) with `tun` persistence, atomic interface-scoped IPv6 RA/RIO sysctls (`udev` + `dhcpcd` `noipv6rs`), secondary Wi-Fi (`wlp7s0`) disablement, `otbr_enabled` declarative rollback, and play-level tags in `ansible/homelab.yml`.

2026-12-16:
- Deployed CSA-certified `matterjs-server` (`Deployment/matter-server`) in namespace `home-assistant` pinned to `homelab1` (`hostNetwork: true`) with NFS storage (`matter-server-data`) for Matter-over-Wi-Fi support. Allowed `home-assistant` egress to `192.168.50.119:5580` and added readiness, storage, and in-pod egress checks to `scripts/verify-cluster.sh`.

2026-12-05:
- Added a kiosk network watchdog (systemd timer) that restarts NetworkManager after 5 minutes offline and reboots with exponential backoff (15m to 4h cap) so WiFi drops self-heal safely.
- Enabled Tier 1 Hermes Agent workload remediation via namespace-scoped `RoleBinding`s (`home-assistant`, `minecraft`, `monitoring`, `nfs-provisioner` for pod restarts; `trivy` for pods and scan jobs) guarded by a `ValidatingAdmissionPolicy` enforcing controller ownership, opt-out labels, and graceful deletion while keeping system and Flux namespaces strictly read-only.

2026-12-01:
- Removed the obsolete HACS init container from Home Assistant; HA 2026.11 replaced HACS with the native Marketplace integration.
- Enabled automations loading in Home Assistant config. Needs a pod restart after merge.

2026-11-14:
- Pre-approved safe scripting command patterns in Hermes Agent config to reduce approval prompts while excluding destructive git and parser bypass rules.

2026-11-08:
- Fixed nfs-provisioner CrashLoopBackOff by adding post-DNAT control-plane master endpoint egress (192.168.50.119:6443) to allow-k8s-api NetworkPolicy.
- Expanded Hermes Agent ClusterRole with read-only diagnostics for container logs, storage classes, networking, batch jobs, metrics, and FluxCD status.

2026-11-07:
- Disabled Wi-Fi power saving in NetworkManager for the Kiosk PC role to prevent ARP resolution timeouts and connection drops.

2026-11-06:
- Configured Hermes Agent with Groq Whisper STT, Edge TTS, and Claude Haiku voice turn routing.
- Added Groq API key (`HERMES_GROQ_API_KEY`) extraction to the secret injection pipeline in `setup/render_secrets.py`.

2026-11-03:
- Configured Hermes Agent with Home Assistant endpoint, token mapping, automated plugin initialization, and enabled the `homeassistant` toolset for Telegram.
- Added bi-directional least-privilege NetworkPolicies enabling secure inter-service communication between Hermes Agent and Home Assistant on TCP port 8123.

2026-11-02:
- Added Home Assistant token (`HERMES_HASS_TOKEN`) extraction to Hermes Agent secret pipeline in `setup/render_secrets.py`.

2026-11-01:
- Configured Renovate Bot to track updates for Flux Helm releases, container images, and K3s engine versions via PRs with GitHub native auto-merge upon approval.

2026-10-31:
- Integrated Google Calendar credentials into Hermes Agent secrets pipeline with memory-backed tmpfs storage.

2026-10-30:
- Integrated LINQ Connect school lunch parameters into Hermes Agent secrets pipeline.

2026-10-25:
- Hardened static analysis & resolved CI PR Trivy misconfiguration findings:
  - Created declarative `trivy.yaml` to exclude upstream FluxCD distribution manifests (`gotk-components.yaml`) and legacy monolithic Home Assistant daemon from blocking PR scans.
  - Hardened `.devcontainer/Dockerfile` by declaring non-root `USER vscode` (`DS-0002`).
  - Refactored `sandbox/hermes-agent/configmap.yaml` and `deployment.yaml` Git credential helper script to prevent static analysis false-positive secret regex triggers (`KSV-0109`).
- Hardened Hermes Agent container & supply chain security:
  - Pinned `alpine:3.21.3` in `initContainers` to immutable SHA256 digest (`@sha256:a8560b36...`) and enforced `readOnlyRootFilesystem: true`.
  - Added `appArmorProfile: { type: RuntimeDefault }` across pod and container security contexts.
  - Hardened `emptyDir` mounts for `/tmp` and `/run` with memory backing (`medium: Memory`) and strict size limits (`64Mi` and `16Mi`) to protect host root filesystems against disk pressure.
- Hardened network isolation and egress defense-in-depth:
  - Applied exhaustive CIDR exclusions to `sandbox/hermes-agent/network-policies/allow-external-egress.yaml`, blocking all RFC1918 Class C subnets (`192.168.0.0/16`), link-local metadata (`169.254.0.0/16`), Tailscale/CGNAT (`100.64.0.0/10`), loopback, and multicast.
  - Enforced cluster-wide egress parity: updated `minecraft` and `monitoring` egress policies to block outbound lateral movement to the private LAN (`192.168.0.0/16`).
  - Preserved Home Assistant egress to maintain local smart device discovery on the LAN.
- Integrated Hermes Agent into the autonomous cluster verification test suite (`scripts/verify-cluster.sh`):
  - Added test 8 (`check_hermes_agent`) validating deployment readiness, PVC binding, and messaging loop activity (23/23 tests passing).
- Re-architected homelab secret management to use Bitwarden CLI (`bw`).
- Added Hermes Agent secret injection support to `setup/inject_secrets_bw.sh` and `setup/render_secrets.py`.
- Implemented Storage, RBAC, and Network Isolation for Hermes Agent (`sandbox/hermes-agent/`).
- Deployed Hermes Agent base GitOps workload (`sandbox/hermes-agent/` and `clusters/homelab/hermes-agent/`).

2026-10-22:
- Hardened Traefik Ingress for Home Assistant:
  - Created Traefik `Middleware` (`home-assistant-headers`) injecting defense-in-depth security headers: `X-Frame-Options: SAMEORIGIN`, `X-Content-Type-Options: nosniff`, `X-XSS-Protection: 1; mode=block`, `Referrer-Policy: strict-origin-when-cross-origin`, and `X-Robots-Tag: noindex, nofollow, nosnippet`.
  - Attached middleware to `home-assistant-ingress` while preserving internal `.lan` HTTP access without forced HTTPS redirects, preventing Kiosk dashboard disruption and browser untrusted certificate blocks.
- Hardened Ansible automation playbooks:
  - Added SSH configuration syntax validation (`validate: '/usr/sbin/sshd -t -f %s'`) and explicit `PermitRootLogin prohibit-password` in common role.
  - Pinned K3s installation version (`INSTALL_K3S_VERSION: "v1.33.5+k3s1"`) in inventory `group_vars/all.yml` and role defaults to prevent unexpected upstream drift and supply-chain tampering.
  - Removed persistent fact caching (`cacheable: yes`) for cluster node tokens in K3s master role to prevent plaintext storage on disk.
  - Dynamically resolved control machine user home directory (`lookup('env', 'HOME')`) for localized kubeconfig storage and ensured secure permissions (`0700` directory, `0600` file).

2026-10-21:
- Hardened secret creation workflow (`setup/create_secrets.sh`): piped secrets via stdin (`--from-file=values.yaml=/dev/stdin`) to eliminate `ps aux` command-line credential exposure, used positional arguments into Python to prevent shell injection, added strict `.env` file permission enforcement (`chmod 600`), and added validation for required variables and sample placeholders.
- Fixed Home Assistant deployment strategy to `Recreate` to prevent `RollingUpdate` dual-instance lock contention on `/config/.ha_run.lock` during upgrades.
- Hardened cluster verification suite (`scripts/verify-cluster.sh`) to detect deployment replica anomalies and enforce strict timeout checking on rollout completions.

2026-10-20:
- Built autonomous cluster verification suite (`scripts/verify-cluster.sh`) with 21 live health checks and `--wait-sync` FluxCD reconciliation polling.
- Built autonomous rollback script (`scripts/rollback.sh`) to automatically revert breaking commits and restore green cluster state.
- Enforced least-privilege network policies (`default-deny`, DNS, K8s API, and storage/external egress) for `nfs-provisioner` and `monitoring` namespaces.
- Pruned Kubernetes API egress (`10.43.0.1:443`) from `home-assistant` and `minecraft` workloads.
- Expanded `home-assistant` ingress NetworkPolicy to explicitly allow multi-node routing via `homelab2`.

2026-05-22:
- Migrated devcontainer configuration from legacy Gemini CLI to Antigravity CLI.
- Replaced GEMINI.md with ANTIGRAVITY.md.

2026-04-28:
- Improved kiosk resiliency by adding an auto-restart loop and an idle-reset monitor.
- Updated Ansible kiosk role to deploy launcher and monitor scripts to ~/.local/bin.
- Configured GNOME autostart entries for persistent dashboard availability.
2026-04-27:
- Fixed Trivy server NetworkPolicy to use correct 'app: trivy' labels
- Increased Trivy server and scan job memory limits to 4Gi to support large images (Home Assistant)
2026-04-26:
- Added Ansible playbook to manage homalab nodes and the kiosk.
2026-04-24:
- Replaced Prometheus/Alertmanager/Grafana monitoring stack with lightweight Robusta for reduced resource usage and high-signal alerting
2026-04-19:
- Update Home Assistant dashboard with VPN toggles
2026-04-18:
- Changing Trivy to cliet-server mode
2026-04-13:
- Fixed Trivy Operator egress NetworkPolicies to allow specific access to the Kubernetes API server
- Fixed Home Assistant and Minecraft NetworkPolicies to allow API server access and corrected broad CIDR exceptions
- Added resource limits and enabled NetworkPolicy for kube-state-metrics to improve stability and connectivity
- Updated devcontainer to make it simpler and include gemini cli so it can access both k8s clusters
- Removing Mealie
2025-12-14:
- Home Assistant is running with family dashboard
2025-11-08:
- Added fully working Minecraft server via Helm chart
- Added network policies to allow ingress traffic from Traefik to Minecraft server restricting everything else
2025-11-02:
- Fixed Trivy Operator network policies. No failed scans anymore
2025-11-01:
- Removed manual network policies for the monitoring stack since could not figure out why default dashboards and default data source were not showing up
- Added very loose network policies via Helm chart values. Would have to revisit later to tighten them up
2025-10-30:
- Added network policies for Trivy Operator
2025-10-27:
- Attempting to add network policies for Mealie. Can't test those in a devcontainer as networking is different there
2025-10-24:
- Configured Alertmanager to send alerts via email
- Added alerting rules in the monitoring stack
2025-10-14:
- Refactored yaml files in the clusters/homelab directory to use values files from the sandbox directory for consistency
- Added some dashboards to the monitoring stack for Traefik and FluxCD
- Added Github Actions workflow to run trivy scans on PRs
2025-10-13:
- Added Trivy Operator for in-cluster security scans
2025-10-12:
- Added pvc to more resources in the monitoring stack to ensure data persistence
- Added ingress for the Alertmanager UI
- Also added more limits and requests to the monitoring stack resources
2025-10-10:
- Split Mealie manifests into separate files for better organization
- Add ingress for Mealie
2025-10-09:
- Added monitoring stack (Prometheus + Grafana + Alertmanager) to the cluster
2025-10-08:
- Updated setup/SETUP.md as i'm done installing k3s
2025-10-07:
- Added setup/debian_bootstrap.sh script for initial Debian setup
2025-10-04:
- Added helm to the devcontainer. Confirmed by installing monitoring stack with helm
- Added setup/SETUP.md with the setup plan and a diagram in mermaid syntax
2025-10-02:
- Made devcontainers work with k3s for easier local development
- Updated README.md with devcontainer instructions
2025-09-29:
- Moved out of the sandbox repo and validated the devcontainer setup
2025-09-28:
- Added devcontainer files
2025-09-27:
- Initial commit
