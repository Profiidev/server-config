{
  description = "Cluster node config";
  nixConfig = {
    extra-substituters = [
      "https://nix-community.cachix.org"
    ];
    extra-trusted-public-keys = [
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
    ];
  };

  inputs = {
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    sops-nix = {
      url = "github:mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
  };

  outputs =
    inputs@{ self, nixpkgs-unstable, ... }:
    let
      hosts = [
        {
          name = "node1";
          ip = "10.0.0.1";
          publicIp = "31.70.85.239";
          master = true;
        }
        {
          name = "node2";
          ip = "10.0.0.2";
          publicIp = "31.70.89.203";
          master = false;
        }
        {
          name = "node3";
          ip = "10.0.0.3";
          publicIp = "31.70.89.205";
          master = false;
        }
      ];

      system =
        host: modules:
        nixpkgs-unstable.lib.nixosSystem {
          specialArgs = {
            lib = nixpkgs-unstable.lib;
            nix-config = (toString inputs.nix-config);
            inherit inputs self host;
          };
          modules = modules;
        };
    in
    {
      nixosConfigurations =
        (builtins.listToAttrs (
          map (host: {
            name = host.name;
            value = system host [
              ./configs/node.nix
            ];
          }) hosts
        ))
        // (builtins.listToAttrs (
          map (host: {
            name = "${host.name}-minimal";
            value = system host [
              ./configs/minimal.nix
            ];
          }) hosts
        ))
        // {
          forgejo =
            system
              {
                name = "forgejo";
              }
              [
                ./configs/forgejo.nix
              ];
        };
    };
}
