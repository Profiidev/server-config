{
  pkgs,
  host,
  lib,
  config,
  ...
}:

let
  pssFile = pkgs.writeText "rke2-pss-custom.yaml" ''
    apiVersion: apiserver.config.k8s.io/v1
    kind: AdmissionConfiguration
    plugins:
      - name: PodSecurity
        configuration:
          apiVersion: pod-security.admission.config.k8s.io/v1beta1
          kind: PodSecurityConfiguration
          defaults:
            enforce: "privileged"
            enforce-version: "latest"
          exemptions:
            usernames: []
            runtimeClasses: []
            namespaces: []
  '';

  # kubelet merges drop-ins after rke2's 00-rke2-defaults.conf, no CLI flag exists for imageMaximumGCAge
  kubeletImageGc = pkgs.writeText "99-image-gc.conf" ''
    apiVersion: kubelet.config.k8s.io/v1beta1
    kind: KubeletConfiguration
    imageMaximumGCAge: 168h
  '';

  configFile = pkgs.writeText "config.yaml" ''
    cni: cilium
    # Cilium's eBPF kube-proxy replacement handles Services
    disable-kube-proxy: true
    profile: cis
    pod-security-admission-config-file: ${pssFile}
    etcd-expose-metrics: true
    kube-controller-manager-arg:
      - bind-address=0.0.0.0
    kube-scheduler-arg:
      - bind-address=0.0.0.0
    kubelet-arg:
      - max-pods=200
    kube-apiserver-arg:
      - "watch-cache-sizes=externalsecrets#20,configmaps#30,services#40,validatingadmissionpolicies#10,nodes#20,apiservices#20"
      # mixed version proxy (beta, default on since 1.36): during upgrades, proxy requests for APIs this server
      # doesn't serve to a peer that does; server-ca signs every apiserver's serving cert (SANs cover 10.0.0.1-3)
      - "peer-ca-file=/var/lib/rancher/rke2/server/tls/server-ca.crt"
      - "peer-advertise-ip=${host.ip}"
    ingress-controller: traefik
    bind-address: ${host.ip}
    # Tailscale operator advertises the ExternalIP as the connector's static endpoint
    node-external-ip: ${host.publicIp}
    # rke2 defaults advertise-address to node-external-ip; the supervisor only binds the internal IP
    advertise-address: ${host.ip}
    tls-san:
      - 10.0.0.1
      - 10.0.0.2
      - 10.0.0.3
  '';
in
{
  services.openiscsi = {
    enable = true;
    name = "iqn.2020-08.org.linux-iscsi.initiatorhost:example";
  };

  boot.supportedFilesystems = [
    "nfs"
    "btrfs"
  ];

  environment.systemPackages = with pkgs; [
    nfs-utils
  ];

  services.rke2 = {
    enable = true;

    extraFlags = [
      "--nonroot-devices"
    ];
    configPath = configFile;
    tokenFile = lib.mkIf (!host.master) config.sops.secrets."rke2_token".path;
    # identical on every server, so the per-server AddOn copies never conflict
    manifests.rke2-cilium-config.content = {
      apiVersion = "helm.cattle.io/v1";
      kind = "HelmChartConfig";
      metadata = {
        name = "rke2-cilium";
        namespace = "kube-system";
      };
      spec.valuesContent = builtins.toJSON {
        kubeProxyReplacement = true;
        # pods get per-packet Service translation, so packets forwarded by the Tailscale connector
        # (and KubeVirt VMs) reach ClusterIPs; socket-LB only covers sockets opened in the pod itself
        socketLB.hostNamespaceOnly = true;
        policyAuditMode = false;
        # restart agents and operator when the cilium-config ConfigMap changes
        rollOutCiliumPods = true;
        operator.rollOutPods = true;
        # no kube-proxy: the agent needs a direct apiserver address before Services work;
        # apiServerURLs fails over between all servers (apiserver binds host.ip only, not localhost)
        k8sServiceHost = "10.0.0.1";
        k8sServicePort = 6443;
        k8s.apiServerURLs = "https://10.0.0.1:6443 https://10.0.0.2:6443 https://10.0.0.3:6443";
        prometheus.enabled = true;
        operator.prometheus.enabled = true;
        # ConfigMaps in kube-system, picked up by the Grafana sidecar (searchNamespace: ALL); PodMonitors live in terraform/crd
        dashboards.enabled = true;
        operator.dashboards.enabled = true;
        hubble = {
          enabled = true;
          relay.enabled = true;
          # no Hubble UI: Radar reads flows from hubble-relay
          metrics = {
            dashboards.enabled = true;
            # label contexts match the bundled Hubble dashboards (namespace and workload, no IPs for cardinality)
            enabled = [
              "dns:labelsContext=source_namespace,destination_namespace"
              "drop:labelsContext=source_namespace,destination_namespace"
              "tcp:labelsContext=source_namespace,destination_namespace"
              "flow:labelsContext=source_namespace,destination_namespace"
              "port-distribution:labelsContext=source_namespace,destination_namespace"
              "icmp:labelsContext=source_namespace,destination_namespace"
              "policy:sourceContext=app|workload-name|pod|reserved-identity;destinationContext=app|workload-name|pod|dns|reserved-identity;labelsContext=source_namespace,destination_namespace"
            ];
          };
          # drops and L7 (DNS) flows as JSON on the agent's stdout, shipped to Loki by Alloy's pod log collection
          export.static = {
            enabled = true;
            filePath = "stdout";
            allowList = [
              ''{"verdict":["DROPPED","ERROR"]}''
              ''{"event_type":[{"type":129}]}''
            ];
            # leaves out node_labels: KubeVirt CPU labels, 91% of the raw log volume
            fieldMask = [
              "time"
              "verdict"
              "drop_reason_desc"
              "IP"
              "l4"
              "l7"
              "Type"
              "traffic_direction"
              "is_reply"
              "node_name"
              "Summary"
              "source_names"
              "destination_names"
              "source.identity"
              "source.namespace"
              "source.pod_name"
              "source.workloads"
              "source.labels"
              "destination.identity"
              "destination.namespace"
              "destination.pod_name"
              "destination.workloads"
              "destination.labels"
            ];
          };
        };
      };
    };
    nodeIP = host.ip;
    serverAddr = lib.mkIf (!host.master) "https://10.0.0.1:9345";
  };

  # Fencing: if rke2 keeps crashing, its containers (etcd, apiserver, cilium, longhorn engines, workloads) run on
  # unsupervised and block failover (incident 2026-11-16). Reboot after ~20 min of continuous failures (~30s per
  # attempt); the window is wide so a cold start waiting for etcd quorum doesn't trigger it.
  systemd.services.rke2-server.unitConfig = {
    StartLimitIntervalSec = "30min";
    StartLimitBurst = 40;
    StartLimitAction = "reboot";
  };

  users.groups.etcd = { };
  users.users.etcd = {
    isSystemUser = true;
    createHome = false;
    description = "etcd user";
    group = "etcd";
  };

  networking.firewall.allowedUDPPorts = [
    30041 # Tailscale connector static endpoint (NodePort)
  ];

  # Cilium routes pod and Service traffic in eBPF; strict reverse path filtering drops it
  networking.firewall.checkReversePath = false;

  networking.firewall.allowedTCPPorts = [
    2222 # SSH
    2022 # Pelican SFTP
    25565 # Minecraft (Pelican HostPort)
  ];

  # cluster-internal ports: node network (ens7) and pod traffic (same node: lxc*/cilium_host, other nodes: cilium_vxlan)
  networking.firewall.interfaces =
    lib.genAttrs
      [
        "ens7"
        "lxc+"
        "cilium_host"
        "cilium_net"
        "cilium_vxlan"
      ]
      (_: {
        allowedTCPPorts = [
          6443 # Kubernetes API server
          9345 # RKE2 server
          2379 # etcd server client API
          2380 # etcd server peer API
          4240 # Cilium health
          4244 # Hubble server (relay peers)
          # metrics
          2381
          9100
          9962 # Cilium agent
          9963 # Cilium operator
          9964 # Cilium embedded Envoy
          9965 # Hubble
          10250
          10257
          10259
        ];
        allowedUDPPorts = [
          8472 # Cilium VXLAN
        ];
      });

  networking.interfaces.ens7 = {
    useDHCP = false;
    ipv4.addresses = [
      {
        address = host.ip;
        prefixLength = 24;
      }
    ];
  };

  systemd.tmpfiles.rules = [
    # Type | Path                                  | Mode | UID | GID | Age | Argument
    # etcd runs as the etcd user (CIS profile); root ownership here would lock it out on every rebuild
    "d      /var/lib/rancher/rke2/server/db/etcd  0700   etcd  etcd  -     -"
    "d      /var/lib/longhorn                     0700   root  root  -     -"
    "h      /var/lib/rancher/rke2/server/db/etcd  -      -     -     -     +C"
    "h      /var/lib/longhorn                     0700   root  root  -     +C"
    "L+     /var/lib/rancher/rke2/agent/etc/kubelet.conf.d/99-image-gc.conf - - - - ${kubeletImageGc}"
  ];
}
