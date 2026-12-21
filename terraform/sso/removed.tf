# The clients and groups are managed with custom resources now. Without these blocks Terraform
# would run the old destroy steps, which delete them from Positron. Remove after the next apply.

removed {
  from = module.longhorn.terraform_data.app_oidc

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.crowdsec.terraform_data.app_oidc

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.garage.terraform_data.app_oidc

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.alloy.terraform_data.app_oidc

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.treafik.terraform_data.app_oidc

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.radar.terraform_data.app_oidc

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.forgejo.terraform_data.app_oidc

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.argocd.terraform_data.app_oidc

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.hibernation.terraform_data.app_oidc

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.grafana.terraform_data.app_oidc

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.sure.terraform_data.app_oidc

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.pelican.terraform_data.app_oidc

  lifecycle {
    destroy = false
  }
}

removed {
  from = terraform_data.vault_oidc_client

  lifecycle {
    destroy = false
  }
}
