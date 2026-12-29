variable "service" {
  type        = string
  description = "Service name, same as the repo name"
}

variable "env" {
  type        = string
  description = "dev or prd"
}

variable "image" {
  type        = string
  description = "Full image address with its version tag"
}

variable "config_file" {
  type        = string
  description = "Path to the service.yaml of the service"
}

variable "infra_env" {
  type        = map(string)
  description = "The env output of the service's .infra folder"
  default     = {}
}

variable "secrets_arn" {
  type        = string
  description = "The secrets_arn output of the service's .infra folder: the secret with the values of its secrets"
  default     = null
}
