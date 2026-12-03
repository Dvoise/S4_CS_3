variable "name_prefix" {
  type    = string
  default = "innovatech"
}
variable "private_subnet_ids" {
  type = list(string)
}
variable "lambda_sg_id" {
  type = string
}
variable "db_host" {
  type = string
}
variable "db_user" {
  type    = string
  default = "admin"
}
variable "db_name" {
  type    = string
  default = "appdb"
}
variable "db_password" {
  type      = string
  sensitive = true
}
variable "demo_temp_password" {
  description = "If set, new hires get this temporary password and no email is sent (reliable for a live demo). Needs 10+ chars, upper, lower, number, symbol."
  type        = string
  default     = ""
  sensitive   = true
}
