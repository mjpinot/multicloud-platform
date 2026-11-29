variable "name"         { type = string }
variable "vpc_cidr"     { type = string; default = "10.0.0.0/16" }
variable "az_count"     { type = number; default = 3 }
variable "cluster_name" { type = string }
variable "onprem_cidrs" { type = list(string); default = [] }
variable "tags"         { type = map(string); default = {} }
