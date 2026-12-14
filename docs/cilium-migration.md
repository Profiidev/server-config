# Calico to Cilium migration

In-place switch of the live cluster from rke2's Calico to rke2's Cilium (branch `feat/cilium-prod`).
rke2 does not support changing the CNI on a running cluster, so this is a planned outage: every pod restarts once.

Rehearsed on a 3-node libvirt copy of the cluster (main config, Calico, Longhorn, NodePort, hostPort,
Calico and terraform-managed policies) on 2026-12-14. Rehearsal timings: API back ~2 min after reboot,
all workloads serving ~12 min after reboot.

Done on production on 2026-12-14: reboot 09:15, API back 09:17, all sites serving again 09:35 after the
Traefik restart (step 8). The notes marked "(live run)" come from that run.

## What rke2 does by itself

- With `cni: cilium` it installs `rke2-cilium` and **uninstalls `rke2-calico` and `rke2-calico-crd`** (helm-delete jobs).
- Both uninstalls run at once. The Calico chart's pre-delete hook (`tigera-operator-uninstall`) needs the
  `operator.tigera.io` CRDs, which the CRD chart has already removed, so it fails in a loop. Leftovers:
  `tigera-operator` and `calico-system` namespaces with crash-looping pods, objects stuck on the
  `tigera.io/cni-protector` finalizer, Calico RBAC, `10-calico.conflist`, Calico CNI binaries and a cgroup
  mount under `/var/run/calico`. Networking is not affected: `05-cilium.conflist` sorts first.
  `just cilium-cleanup-calico` removes all of it.
- `disable-kube-proxy` removes the kube-proxy static pod. The reboot clears its iptables rules.
- Calico policies vanish with the Calico CRDs. Until terraform applies the Cilium policies, only rke2's CIS
  NetworkPolicies apply (and Cilium starts in audit mode anyway).

## Before

0. Reach the API without the cluster network: the default kubeconfig goes through Tailscale and an
   in-cluster Service, which are down during the switch. Tunnel to node1 and point a kubeconfig copy at it:

   ```sh
   ssh -N -L 16443:10.0.0.1:6443 root@<node1-public-ip>
   sed 's|server: https://.*|server: https://127.0.0.1:16443|' kubeconfig > kubeconfig-ssh
   ```

1. Back up the volumes you need off-cluster. The Longhorn backup target is Garage, which itself runs on
   Longhorn in this cluster, so in-cluster backups do not survive a cluster loss. At least:
   `vault operator raft snapshot save`, a `pg_dump` of Postgres, Forgejo repositories.
2. Pause Argo CD auto-sync, so it does not fight the scale-down.
3. Scale workloads with Longhorn volumes to 0 and wait until all volumes are `detached`:
   `kubectl -n longhorn get volumes.longhorn.io`. Write the old replica counts down first. Also scale the
   controllers that scale workloads back up: `hibernation`, `pelican-k8s-operator`, `pelican-k8s-gateway`.
   (live run) Keep `mimir-rollout-operator` running until the Mimir StatefulSets are at 0: its
   `prepare-downscale` webhook rejects scaling them otherwise. Loki's StatefulSet has
   `persistentVolumeClaimRetentionPolicy.whenScaled: Delete`, so scaling it to 0 deletes its PVC (local
   WAL/cache only, chunks live in Garage).
4. etcd snapshot on node1: `rke2 etcd-snapshot save --name pre-cilium`

## Switch

5. Stage the new config on all nodes without restarting rke2:

   ```sh
   export NIX_SSHOPTS="-o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no"
   for n in 1 2 3; do
     nixos-rebuild boot --flake ./nix#node$n --target-host root@<nodeN-ip> --build-host root@<nodeN-ip>
   done
   ```

6. Reboot all three nodes at the same time (`systemctl reboot` on each). etcd needs 2 of 3 to come back.
7. Wait for the API and Cilium:

   ```sh
   kubectl get --raw /readyz
   kubectl -n kube-system rollout status ds/cilium
   ```

8. Remove the Calico leftovers: `just cilium-cleanup-calico <node1-ip> <node2-ip> <node3-ip>`.
   (live run) Restart Traefik once Cilium is up: `kubectl -n kube-system rollout restart ds/rke2-traefik`.
   Traefik starts before pod egress works and fails to download its plugins (CrowdSec bouncer, OIDC). The
   `websecure` entrypoint uses the bouncer middleware, so every HTTPS router returns 404 until the restart.
9. Apply terraform, `crd` first: its `default-deny` must exist before the namespaced Cilium policies, or
   those isolate their namespaces without the DNS/cluster allows. Order as in `terraform/README.md`.
   Terraform drops the vanished Calico objects from state and creates the Cilium ones; no `state rm` needed.
10. Scale workloads back up, re-enable Argo CD auto-sync. (live run) `apps` timed out waiting for the
    forgejo-runner rollout while Forgejo was down (its init needs Positron's OIDC through Traefik); a second
    `apply` after step 8's Traefik restart was clean.
11. Charts from the helm-charts repo that ship Calico `NetworkPolicy` objects fail to sync until they ship
    Cilium policies (helm-charts `feat/cilium-network-policies`).

## After

12. Check: NodePort 30041 (Tailscale), hostPorts (Pelican 25565, Traefik), Radar's Traffic view, Grafana
    Cilium/Hubble dashboards.
13. Leave `policyAuditMode` on for a few days. Look for unexpected audited flows:

    ```sh
    kubectl -n kube-system exec ds/cilium -c cilium-agent -- hubble observe --verdict AUDIT --last 100
    ```

    or in Loki: `{container="cilium-agent"} |= "AUDIT"`. Then set `policyAuditMode = false` in
    `nix/modules/rke2.nix` and rebuild the nodes (`rollOutCiliumPods` restarts the agents).

(live run) The default-deny's HTTP visibility originally included port 8080. argocd-server serves TLS on
8080, Envoy answered its probes with plain HTTP and the pod crash-looped, so 8080 is no longer parsed.

## Rollback

Not rehearsed. Revert to `main`, `nixos-rebuild boot` on all nodes, reboot all three. rke2 then reinstalls
Calico and uninstalls Cilium. If the cluster state is broken, restore the `pre-cilium` etcd snapshot
(`rke2 server --cluster-reset --cluster-reset-restore-path=...` on node1, see the rke2 backup docs).
