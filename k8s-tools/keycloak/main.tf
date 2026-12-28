# https://www.keycloak.org/operator/installation
# The operator manifests are vendored from:
# https://github.com/keycloak/keycloak-k8s-resources/tree/26.8.4/kubernetes

locals {
  operator_crd_manifests = merge([
    for file_name in fileset(path.module, "operator-manifests/*-v1.yml") : {
      for index, manifest in split("---", file("${path.module}/${file_name}")) :
      "${file_name}-${index}" => manifest
      if trimspace(manifest) != ""
    }
  ]...)

  operator_manifests = {
    for index, manifest in split("---", file("${path.module}/operator-manifests/kubernetes.yml")) :
    tostring(index) => manifest
    if trimspace(manifest) != ""
  }
}

module "security_group" {
  source  = "terraform-aws-modules/security-group/aws"
  version = "~> 6.0"

  name   = "keycloak-postgresql-db-sg"
  vpc_id = var.vpc_id

  ingress_rules = {
    postgres_from_vpc = {
      from_port   = 5432
      to_port     = 5432
      ip_protocol = "tcp"
      description = "PostgreSQL access from within VPC"
      cidr_ipv4   = var.vpc_cidr_block
    }
  }

  tags = var.tags
}

module "db" {
  source  = "terraform-aws-modules/rds/aws"
  version = "7.2.2"

  identifier                     = "keycloak-postgresql-db"
  instance_use_identifier_prefix = true

  create_db_option_group    = false
  create_db_parameter_group = false

  engine               = "postgres"
  engine_version       = "17"
  family               = "postgres17"
  major_engine_version = "17"
  instance_class       = "db.t3.medium"

  storage_type          = "gp3"
  allocated_storage     = 20
  max_allocated_storage = 100

  db_name                     = "keycloak"
  username                    = "keycloak"
  manage_master_user_password = true
  port                        = 5432

  publicly_accessible = false

  db_subnet_group_name   = var.database_subnet_group_name
  vpc_security_group_ids = [module.security_group.id]

  skip_final_snapshot = true

  tags = var.tags

  depends_on = [module.security_group]
}

data "aws_secretsmanager_secret_version" "database" {
  secret_id = module.db.db_instance_master_user_secret_arn
}

resource "random_password" "admin" {
  length  = 32
  special = false
}

resource "kubectl_manifest" "namespace" {
  yaml_body = yamlencode({
    apiVersion = "v1"
    kind       = "Namespace"
    metadata = {
      name = "keycloak"
    }
  })
}

resource "kubectl_manifest" "operator_crd" {
  for_each  = local.operator_crd_manifests
  yaml_body = each.value
}

resource "kubectl_manifest" "operator" {
  for_each           = local.operator_manifests
  yaml_body          = each.value
  override_namespace = "keycloak"
  depends_on         = [kubectl_manifest.namespace, kubectl_manifest.operator_crd]
}

resource "kubectl_manifest" "database_secret" {
  yaml_body = yamlencode({
    apiVersion = "v1"
    kind       = "Secret"
    metadata = {
      name      = "keycloak-db-secret"
      namespace = "keycloak"
    }
    type = "Opaque"
    stringData = {
      username = "keycloak"
      password = jsondecode(data.aws_secretsmanager_secret_version.database.secret_string)["password"]
    }
  })

  depends_on = [module.db, kubectl_manifest.namespace]
}

resource "kubectl_manifest" "admin_secret" {
  yaml_body = yamlencode({
    apiVersion = "v1"
    kind       = "Secret"
    metadata = {
      name      = "keycloak-admin-secret"
      namespace = "keycloak"
    }
    type = "Opaque"
    stringData = {
      username = "admin"
      password = random_password.admin.result
    }
  })

  depends_on = [kubectl_manifest.namespace]
}

resource "kubectl_manifest" "keycloak" {
  yaml_body = yamlencode({
    apiVersion = "k8s.keycloak.org/v2beta1"
    kind       = "Keycloak"
    metadata = {
      name      = "keycloak"
      namespace = "keycloak"
    }
    spec = {
      instances = 1
      db = {
        vendor   = "postgres"
        host     = module.db.db_instance_address
        database = "keycloak"
        usernameSecret = {
          name = "keycloak-db-secret"
          key  = "username"
        }
        passwordSecret = {
          name = "keycloak-db-secret"
          key  = "password"
        }
      }
      http = {
        httpEnabled = true
        httpPort    = 8080
      }
      hostname = {
        strict = false
      }
      bootstrapAdmin = {
        user = {
          secret = "keycloak-admin-secret"
        }
      }
    }
  })

  depends_on = [
    kubectl_manifest.operator,
    kubectl_manifest.database_secret,
    kubectl_manifest.admin_secret
  ]
}
