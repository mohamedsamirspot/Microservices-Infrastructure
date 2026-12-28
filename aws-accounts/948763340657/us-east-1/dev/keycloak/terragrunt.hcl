skip = !read_terragrunt_config(find_in_parent_folders("env.hcl")).locals.enable_keycloak

terraform {
  source = "${find_in_parent_folders("k8s-tools")}/keycloak"
}

include "root" {
  path   = find_in_parent_folders("root.hcl")
  expose = true
}

include "shared-providers" {
  path = find_in_parent_folders("shared-providers.hcl")
}

dependencies {
  paths = [
    "${get_terragrunt_dir()}/../aws-network",
    "${get_terragrunt_dir()}/../aws-eks",
    "${get_terragrunt_dir()}/../karpenter"
  ]
}

dependency "vpc" {
  config_path = "${get_terragrunt_dir()}/../aws-network"

  mock_outputs = {
    vpc_id                    = "vpc-mock"
    vpc_cidr_block             = "10.0.0.0/16"
    database_subnet_group_name = "db-subnet-group-mock"
  }
}

dependency "eks" {
  config_path = "${get_terragrunt_dir()}/../aws-eks"

  mock_outputs = {
    cluster_name                       = "eks-mock-cluster"
    cluster_endpoint                   = "https://eks-mock-endpoint"
    cluster_certificate_authority_data = ""
  }
}

dependency "karpenter" {
  config_path = "${get_terragrunt_dir()}/../karpenter"
  skip_outputs = true
}

inputs = {
  vpc_id                    = dependency.vpc.outputs.vpc_id
  vpc_cidr_block             = dependency.vpc.outputs.vpc_cidr_block
  database_subnet_group_name = dependency.vpc.outputs.database_subnet_group_name
  tags                       = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals.tags
}

generate "provider-keycloak" {
  path      = "provider-keycloak.tf"
  if_exists = "overwrite_terragrunt"
  contents  = <<EOF
provider "kubectl" {
  host                   = "${dependency.eks.outputs.cluster_endpoint}"
  cluster_ca_certificate = base64decode("${dependency.eks.outputs.cluster_certificate_authority_data}")
  load_config_file       = false
  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = ["eks", "get-token", "--cluster-name", "${dependency.eks.outputs.cluster_name}"]
  }
}
EOF
}
