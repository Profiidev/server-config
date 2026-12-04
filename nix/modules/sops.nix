{
  inputs,
  lib,
  pkgs,
  ...
}:

let
  # Post-quantum (ML-KEM-768 + X25519) host key. `just set-host-key` normally creates it before the first full rebuild.
  pqKeyFile = "/var/lib/sops-nix/key.txt";
in
{
  imports = [
    inputs.sops-nix.nixosModules.sops
  ];

  sops = {
    defaultSopsFile = ../sops.yaml;
    validateSopsFiles = false;

    age = {
      keyFile = pqKeyFile;
      # sops-nix only orders setupSecrets after generate-age-key when this is set; script overridden below to use -pq
      generateKey = true;
      # ssh-derived keys are X25519 only
      sshKeyPaths = [ ];
    };
    # default imports the RSA ssh host key as a GPG key, unused
    gnupg.sshKeyPaths = [ ];

    secrets."rke2_token" = {
      owner = "root";
      group = "wheel";
    };
  };

  # upstream generate-age-key runs plain age-keygen (X25519 only)
  system.activationScripts.generate-age-key = lib.mkForce (
    lib.stringAfter [ ] ''
      if [[ ! -f ${pqKeyFile} ]]; then
        echo generating post-quantum age key...
        mkdir -p ${dirOf pqKeyFile}
        (umask 077; ${pkgs.age}/bin/age-keygen -pq -o ${pqKeyFile})
      fi
    ''
  );
}
