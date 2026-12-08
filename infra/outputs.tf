output "container_id" {
  description = "Staging container ID"
  value       = docker_container.sentiment_staging.id
}

output "app_url" {
  description = "Staging application URL"
  value       = "http://127.0.0.1:${var.app_port}"
}

output "network_name" {
  description = "Docker network name"
  value       = docker_network.cicd.name
}