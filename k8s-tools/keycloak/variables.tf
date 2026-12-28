variable "vpc_id" {
  description = "VPC where the Keycloak database is created"
  type        = string
}

variable "vpc_cidr_block" {
  description = "VPC CIDR allowed to access the Keycloak database"
  type        = string
}

variable "database_subnet_group_name" {
  description = "Private database subnet group for the Keycloak database"
  type        = string
}

variable "tags" {
  description = "Map of tags to assign"
  type        = map(string)
  default = {
    project   = "eks-cluster"
    terraform = "true"
  }
}
