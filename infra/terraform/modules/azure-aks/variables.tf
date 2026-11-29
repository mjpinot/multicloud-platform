variable "name"               { type = string }
variable "resource_group"    { type = string }
variable "location"          { type = string; default = "westeurope" }
variable "kubernetes_version" { type = string; default = "1.32" }
variable "subnet_id"         { type = string }
variable "tenant_id"         { type = string }
variable "tags"              { type = map(string); default = {} }
variable "private_cluster"   { type = bool; default = true }
