resource "kubectl_manifest" "default_deny" {
  yaml_body = <<YAML
apiVersion: cilium.io/v2
kind: CiliumClusterwideNetworkPolicy
metadata:
  name: default-deny
spec:
  # selecting a pod turns on default deny for it; only cluster-internal and private-range traffic is allowed
  endpointSelector:
    matchExpressions:
      - key: k8s:io.kubernetes.pod.namespace
        operator: NotIn
        values: ["kube-system", "kube-public"]
  egress:
  # DNS through Cilium's DNS proxy: Hubble sees queries and answers (L7 visibility)
  - toEndpoints:
    - matchLabels:
        k8s:io.kubernetes.pod.namespace: kube-system
        k8s-app: kube-dns
    toPorts:
    - ports:
      - port: "53"
        protocol: ANY
      rules:
        dns:
        - matchPattern: "*"
  # CIDR rules never match cluster identities (pods, nodes, apiserver), so allow them by entity
  - toEntities:
    - cluster
    - kube-apiserver
  - toCIDR:
    - 10.0.0.0/8
    - 172.16.0.0/12
    - 192.168.0.0/16
  ingress:
  # HTTP visibility: Envoy parses these ports and allows every request; non-HTTP traffic on them breaks
  # (an L7 rule wins over the plain allows below for the same port)
  - fromEntities:
    - cluster
    toPorts:
    - ports:
      - port: "80"
        protocol: TCP
      - port: "8080"
        protocol: TCP
      - port: "3000"
        protocol: TCP
      - port: "8000"
        protocol: TCP
      rules:
        http:
        - {}
  - fromCIDR:
    - 10.0.0.0/8
    - 172.16.0.0/12
    - 192.168.0.0/16
    toPorts:
    - ports:
      - port: "80"
        protocol: TCP
      - port: "8080"
        protocol: TCP
      - port: "3000"
        protocol: TCP
      - port: "8000"
        protocol: TCP
      rules:
        http:
        - {}
  - fromEntities:
    - cluster
  - fromCIDR:
    - 10.0.0.0/8
    - 172.16.0.0/12
    - 192.168.0.0/16
  YAML
}
