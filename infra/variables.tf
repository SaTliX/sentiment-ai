variable "image_tag" {
  description = "Docker image tag to deploy (the commit SHA)"
  type        = string
  default     = "latest"
}
variable "app_port" {
  description = "Staging port on the host (bound to 127.0.0.1)"
  type        = number
  default     = 8001
}
variable "container_name" {
  description = "Staging container name"
  type        = string
  default     = "sentiment-staging"
}
variable "docker_host" {
  description = "Docker daemon socket"
  type        = string
  default     = "unix:///var/run/docker.sock"
}
variable "grafana_admin_password" {
  description = "Grafana admin password (Jenkins passes it as TF_VAR_grafana_admin_password)"
  type        = string
  sensitive   = true
}
