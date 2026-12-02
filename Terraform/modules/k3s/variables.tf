variable "name_prefix" {
  type    = string
  default = "innovatech"
}

variable "vpc_id" {
  type = string
}

variable "private_subnet_ids" {
  description = "Private subnets (one per AZ) for the k3s server and the node pools"
  type        = list(string)
}

variable "public_subnet_ids" {
  description = "Public subnets (one per AZ) for the portal ALB"
  type        = list(string)
}

variable "k3s_sg_id" {
  description = "Security group of all k3s nodes (created in the security module, also allowed to reach MySQL)"
  type        = string
}

variable "monitoring_sg_id" {
  description = "Monitoring security group, allowed to scrape node_exporter (9100) on the nodes"
  type        = string
}

variable "k3s_version" {
  description = "Pinned k3s release. Check https://github.com/k3s-io/k3s/releases for a current stable tag."
  type        = string
  default     = "v1.31.4+k3s1"
}

variable "server_instance_type" {
  type    = string
  default = "t3.small" # k3s server + Traefik needs ~2 GB RAM, t3.micro is too small
}

variable "node_pools" {
  description = "Worker node pools. Each pool is an ASG whose nodes get the label pool=<key>."
  type = map(object({
    instance_type = string
    min           = number
    desired       = number
    max           = number
    attach_to_alb = bool
  }))
  default = {
    system = { instance_type = "t3.small", min = 1, desired = 1, max = 1, attach_to_alb = false }
    # the HR portal workloads (2 nodes so a node failure can be tested)
    app = { instance_type = "t3.small", min = 2, desired = 2, max = 3, attach_to_alb = true }
  }
}

variable "allowed_ingress_cidrs" {
  description = "Who may reach the portal ALB on port 80."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}
