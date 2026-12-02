variable "private_subnet_blue_id" {
  type = string
}
variable "db_sg_id" {
  type = string
}

variable "db_name" {
  type    = string
  default = "appdb"
}
variable "db_username" {
  type    = string
  default = "admin"
}
variable "db_password" {
  type      = string
  sensitive = true
}

variable "lifecycle_db_password" {
  description = "Password of the least-privilege 'lifecycle' user used by the portal API and onboarding Lambdas"
  type        = string
  sensitive   = true
}

variable "soar_db_password" {
  type      = string
  sensitive = true
}

variable "grafana_db_password" {
  type      = string
  sensitive = true
}

variable "data_volume_size_gb" {
  description = "Size of the persistent MySQL data volume"
  type        = number
  default     = 10
}
