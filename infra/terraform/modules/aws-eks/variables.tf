variable "name"               { type = string }
variable "kubernetes_version" { type = string; default = "1.32" }
variable "vpc_id"             { type = string }
variable "private_subnet_ids" { type = list(string) }
variable "kms_key_arn"        { type = string }
variable "public_api_access"  { type = bool; default = false }
variable "tags"               { type = map(string); default = {} }
