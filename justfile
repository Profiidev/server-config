pwd := source_dir()
config_path := pwd + "/terraform"
vars_path := pwd + "/vars.tfvars"
secret_path := pwd + "/secrets.tfvars"
kubeconfig_path := pwd + "/kubeconfig"
nix_path := pwd + "/nix"
secrets_path := nix_path + "/sops.yaml"

export KUBECONFIG := kubeconfig_path

init CONFIG:
  terraform -chdir={{config_path}}/{{CONFIG}} init

apply CONFIG:
  terraform -chdir={{config_path}}/{{CONFIG}} apply -var-file={{vars_path}} -var-file={{secret_path}} -auto-approve

destroy CONFIG:
  terraform -chdir={{config_path}}/{{CONFIG}} destroy -var-file={{vars_path}} -var-file={{secret_path}}

plan CONFIG:
  terraform -chdir={{config_path}}/{{CONFIG}} plan -var-file={{vars_path}} -var-file={{secret_path}}

fmt CONFIG:
  terraform -chdir={{config_path}}/{{CONFIG}} fmt

validate CONFIG:
  terraform -chdir={{config_path}}/{{CONFIG}} validate

fmt-all:
  #!/usr/bin/env bash
  set -euo pipefail

  # all dirs in config_path except for modules
  CONFIG_DIRS=$(find {{config_path}} -type d -maxdepth 1 -mindepth 1 ! -name "modules" -exec basename {} \;)
  for dir in $CONFIG_DIRS; do
    echo "Formatting $dir..."
    just fmt $dir
  done

  # all dirs in config_path/modules
  MODULE_DIRS=$(find {{config_path}}/modules -type d -maxdepth 1 -mindepth 1 -exec basename {} \;)
  for dir in $MODULE_DIRS; do
    echo "Formatting module $dir..."
    just fmt modules/$dir
  done

validate-all:
  #!/usr/bin/env bash
  set -euo pipefail

  # all dirs in config_path except for modules
  CONFIG_DIRS=$(find {{config_path}} -type d -maxdepth 1 -mindepth 1 ! -name "modules" -exec basename {} \;)
  for dir in $CONFIG_DIRS; do
    echo "Validating $dir..."
    just validate $dir
  done

install CONFIG IP USER="root":
  #!/usr/bin/env bash
  set -euo pipefail

  nix run github:nix-community/nixos-anywhere -- \
    --flake {{nix_path}}#{{CONFIG}}-minimal \
    --target-host {{USER}}@{{IP}} \
    --build-on remote

  # wait for ssh to be available
  until ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -o ServerAliveInterval=10 -o ServerAliveCountMax=3 {{USER}}@{{IP}} "echo SSH is available"; do
    sleep 5
  done

  just update-keys {{CONFIG}} {{IP}} {{USER}}

  echo "Installation complete. Rebuilding configuration on {{IP}}..."
  just rebuild {{CONFIG}} {{IP}} {{USER}} true
  echo "Rebuild complete. Copying kubeconfig from {{IP}}..."

  # Only if this is the master node
  if [[ "{{CONFIG}}" == "node1" ]]; then
    just copy-kubeconfig {{IP}} {{USER}}
    just update-token {{CONFIG}} {{IP}} {{USER}}
  fi

update-token CONFIG IP USER="root":
  #!/usr/bin/env bash
  set -euo pipefail
  echo "Fetching RKE2 token into sops.yaml..."
  ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -o ServerAliveInterval=10 -o ServerAliveCountMax=3 {{USER}}@{{IP}} "sudo cat /var/lib/rancher/rke2/server/node-token" | just set-rke2-token
  git add {{secrets_path}}
  git commit -m "chore: update RKE2 token"

# Creates the host's post-quantum age key on the host if missing and adds its public key to .sops.yaml
set-host-key CONFIG IP USER="root":
  #!/usr/bin/env bash
  set -euo pipefail

  echo "Reading post-quantum age key of {{CONFIG}} (generated on the host if missing)..."
  # remote login shell is fish, so run the script through bash
  export AGE_KEY=$(ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -o ServerAliveInterval=10 -o ServerAliveCountMax=3 {{USER}}@{{IP}} bash -s <<'EOF'
  K=/var/lib/sops-nix/key.txt
  if ! sudo test -f $K; then
    sudo mkdir -p /var/lib/sops-nix
    sudo sh -c "umask 077; nix shell nixpkgs#age -c age-keygen -pq -o $K"
  fi
  sudo sed -n "s/^# public key: //p" $K
  EOF
  )
  if [[ $AGE_KEY != age1pq1* ]]; then
    echo "Expected an age1pq1 key from {{IP}}, got: ${AGE_KEY:0:20}" >&2
    exit 1
  fi

  if [[ -n $(yq ".keys.hosts[] | select(anchor == \"{{CONFIG}}\")" "{{nix_path}}/.sops.yaml") ]]; then
    yq -i '(.keys.hosts[] | select(anchor == "{{CONFIG}}")) = strenv(AGE_KEY)' "{{nix_path}}/.sops.yaml"
  else
    yq -i '.keys.hosts += [strenv(AGE_KEY)] | .keys.hosts[-1] anchor = "{{CONFIG}}"' "{{nix_path}}/.sops.yaml"
  fi

  if [[ -z $(yq ".creation_rules[0].key_groups[0].age[] | select(alias == \"{{CONFIG}}\")" "{{nix_path}}/.sops.yaml") ]]; then
    yq -i '.creation_rules[0].key_groups[0].age += ["'"{{CONFIG}}"'"]' {{nix_path}}/.sops.yaml
    yq -i '.creation_rules[0].key_groups[0].age[-1] alias = "'"{{CONFIG}}"'"' {{nix_path}}/.sops.yaml
  fi
  echo "Updated .sops.yaml with post-quantum age key for {{CONFIG}}"

update-keys CONFIG IP USER="root":
  #!/usr/bin/env bash
  set -euo pipefail

  just set-host-key {{CONFIG}} {{IP}} {{USER}}
  just rekey

  git add {{secrets_path}}
  git add {{nix_path}}/.sops.yaml
  git commit -m "chore: update age key for {{CONFIG}}"

rebuild CONFIG IP USER="root" INSECURE_SSH="true":
  #!/usr/bin/env bash
  set -euo pipefail

  if [[ "{{INSECURE_SSH}}" == "true" ]]; then
    export NIX_SSHOPTS="-o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -o ServerAliveInterval=10 -o ServerAliveCountMax=3"
  fi

  # Check if nh is available
  if ! command -v nh &> /dev/null; then
    CMD="nixos-rebuild switch --flake"
  else
    CMD="nh os switch"
  fi

  $CMD {{nix_path}}#{{CONFIG}} \
    --target-host {{USER}}@{{IP}} \
    --build-host {{USER}}@{{IP}}

rekey:
  cd {{nix_path}} && sops updatekeys -y {{secrets_path}}

edit-secrets:
  cd {{nix_path}} && EDITOR="nvim" sops {{secrets_path}}

# Reads the token from stdin and writes a freshly encrypted sops.yaml (new data key, no decrypt of the old file needed)
set-rke2-token:
  cd {{nix_path}} && awk 'NF {printf "rke2_token: \"%s\"\n", $0}' \
    | sops encrypt --filename-override sops.yaml --input-type yaml --output-type yaml /dev/stdin > sops.yaml.new \
    && mv sops.yaml.new sops.yaml

# One-shot move of sops.yaml to post-quantum-only recipients (see nix/modules/sops.nix). Does not commit.
migrate-pq NODE1_IP NODE2_IP NODE3_IP USER="root":
  #!/usr/bin/env bash
  set -euo pipefail

  just set-host-key node1 {{NODE1_IP}} {{USER}}
  just set-host-key node2 {{NODE2_IP}} {{USER}}
  just set-host-key node3 {{NODE3_IP}} {{USER}}

  # the old file is only decryptable by the nodes' ssh-derived keys, so re-encrypt from the live token
  ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -o ServerAliveInterval=10 -o ServerAliveCountMax=3 {{USER}}@{{NODE1_IP}} "sudo cat /var/lib/rancher/rke2/server/node-token" | just set-rke2-token

  if yq '.sops.age[].recipient' {{secrets_path}} | grep -v '^age1pq1'; then
    echo "sops.yaml still has non post-quantum recipients" >&2
    exit 1
  fi

  for n in "node1 {{NODE1_IP}}" "node2 {{NODE2_IP}}" "node3 {{NODE3_IP}}"; do
    set -- $n
    just rebuild $1 $2 {{USER}}
    ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -o ServerAliveInterval=10 -o ServerAliveCountMax=3 {{USER}}@$2 "sudo test -s /run/secrets/rke2_token" \
      || { echo "$1 cannot decrypt rke2_token" >&2; exit 1; }
  done
  echo "Done. Review and commit nix/.sops.yaml, nix/sops.yaml and nix/modules/sops.nix."

# Rotates the RKE2 server token (old one sits in public git history encrypted to X25519 keys). Does not commit.
rotate-rke2-token NODE1_IP NODE2_IP NODE3_IP USER="root":
  #!/usr/bin/env bash
  set -euo pipefail
  SSH="ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -o ServerAliveInterval=10 -o ServerAliveCountMax=3"

  # token generated on node1, never printed
  $SSH {{USER}}@{{NODE1_IP}} bash -s <<'EOF'
  sudo rke2 token rotate \
    --token "$(sudo cat /var/lib/rancher/rke2/server/node-token)" \
    --new-token "$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  EOF
  $SSH {{USER}}@{{NODE1_IP}} "sudo cat /var/lib/rancher/rke2/server/node-token" | just set-rke2-token

  just rebuild node2 {{NODE2_IP}} {{USER}}
  just rebuild node3 {{NODE3_IP}} {{USER}}

  # one server at a time keeps etcd quorum
  for n in "node1 {{NODE1_IP}}" "node2 {{NODE2_IP}}" "node3 {{NODE3_IP}}"; do
    set -- $n
    $SSH {{USER}}@$2 "sudo systemctl restart rke2-server"
    kubectl wait --for=condition=Ready node/$1 --timeout=15m
  done
  echo "Token rotated. Review and commit nix/sops.yaml."

copy-kubeconfig IP USER="root":
  scp -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -o ServerAliveInterval=10 -o ServerAliveCountMax=3 {{USER}}@{{IP}}:/etc/rancher/rke2/rke2.yaml {{kubeconfig_path}}

copy-kubeconfig-fixed IP USER="root" NEW_IP="kubernetes.default.svc.cluster.local:443":
  just copy-kubeconfig {{IP}} {{USER}}
  sed -i 's|server: https://.*|server: https://{{NEW_IP}}|' {{kubeconfig_path}}

forgejo-image:
  nix build {{nix_path}}#nixosConfigurations.forgejo.config.system.build.diskoImagesScript --accept-flake-config && {{pwd}}/result && qemu-img convert -f raw -O qcow2 {{pwd}}/main.raw {{pwd}}/main.qcow2 && rm {{pwd}}/main.raw

forgejo-image-upload:
  #!/usr/bin/env bash
  kubectl -n kubevirt get dv nixos-forgejo > /dev/null 2>&1 && echo "DataVolume nixos-forgejo already exists, skipping upload" && exit 0 || true

  CMD="virtctl image-upload dv nixos-forgejo --size=3Gi --image-path={{pwd}}/main.qcow2 --access-mode=ReadWriteOnce -n kubevirt --uploadproxy-url=https://localhost:8443 --insecure"
  eval $CMD
  kubectl port-forward -n kubevirt svc/cdi-uploadproxy 8443:443 &
  PF_PID=$!
  trap "kill $PF_PID" EXIT
  sleep 5
  eval $CMD

# After the Cilium switch: remove what rke2's failed rke2-calico uninstall leaves behind (pre-delete hook dies once the CRD chart is gone)
cilium-cleanup-calico NODE1_IP NODE2_IP NODE3_IP USER="root":
  #!/usr/bin/env bash
  # no pipefail: every step is idempotent and an empty grep is fine; finalizer patches race with deletions (|| true)
  set -eu
  # stuck on finalizers of the operator that no longer runs
  kubectl get installations.operator.tigera.io -o name 2>/dev/null | xargs -r kubectl patch --type=merge -p '{"metadata":{"finalizers":null}}' || true
  # the operator's cni-protector finalizer on calico-system ServiceAccounts blocks namespace deletion
  kubectl -n calico-system get serviceaccount -o name 2>/dev/null | xargs -r kubectl -n calico-system patch --type=merge -p '{"metadata":{"finalizers":null}}' || true
  kubectl delete namespace tigera-operator calico-system --ignore-not-found --wait=false
  kubectl get crd -o name | grep -E 'projectcalico.org|tigera.io' | xargs -r kubectl delete
  # same cni-protector finalizer on the CNI plugin's ClusterRoles/Bindings
  kubectl get clusterrole,clusterrolebinding -o name | grep -E '/(calico|tigera)' | xargs -r kubectl patch --type=merge -p '{"metadata":{"finalizers":null}}' || true
  kubectl get clusterrole,clusterrolebinding -o name | grep -E '/(calico|tigera)' | xargs -r kubectl delete --ignore-not-found
  kubectl -n kube-system delete secret -l name=rke2-calico,owner=helm --ignore-not-found
  kubectl -n kube-system delete secret -l name=rke2-calico-crd,owner=helm --ignore-not-found
  kubectl wait --for=delete namespace/tigera-operator namespace/calico-system --timeout=5m 2>/dev/null || true
  # calico-node mounted a cgroup2 fs under /var/run/calico
  for ip in {{NODE1_IP}} {{NODE2_IP}} {{NODE3_IP}}; do
    ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -o LogLevel=ERROR {{USER}}@$ip \
      "umount /var/run/calico/cgroup 2>/dev/null; rm -rf /etc/cni/net.d/10-calico.conflist /etc/cni/net.d/calico-kubeconfig /var/lib/calico /var/run/calico /var/log/calico /opt/cni/bin/calico /opt/cni/bin/calico-ipam"
  done
  echo "Calico leftovers removed"
