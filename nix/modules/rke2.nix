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
    cni: calico
    profile: cis
    pod-security-admission-config-file: ${pssFile}
    etcd-expose-metrics: true
    kube-controller-manager-arg:
      - bind-address=0.0.0.0
    kube-scheduler-arg:
      - bind-address=0.0.0.0
    kube-proxy-arg:
      - metrics-bind-address=0.0.0.0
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
    nodeIP = host.ip;
    serverAddr = lib.mkIf (!host.master) "https://10.0.0.1:9345";
  };

  # Fencing: if rke2 keeps crashing, its containers (etcd, apiserver, typha, longhorn engines, workloads) run on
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

  networking.firewall.allowedTCPPorts = [
    6443 # Kubernetes API server
    9345 # RKE2 server
    5473 # calico
    2379 # etcd server client API
    2380 # etcd server peer API
    2222 # SSH
    2022 # Pelican SFTP
    25565 # Minecraft (Pelican HostPort)
    # metrics
    2381
    9100
    10249
    10250
    10257
    10259
  ];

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
    "d      /var/lib/rancher/rke2/server/db/etcd  0700   root  root  -     -"
    "d      /var/lib/longhorn                     0700   root  root  -     -"
    "h      /var/lib/rancher/rke2/server/db/etcd  -      -     -     -     +C"
    "h      /var/lib/longhorn                     0700   root  root  -     +C"
    "L+     /var/lib/rancher/rke2/agent/etc/kubelet.conf.d/99-image-gc.conf - - - - ${kubeletImageGc}"
  ];
}
