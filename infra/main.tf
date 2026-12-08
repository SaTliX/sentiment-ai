terraform {
  required_providers {
    docker = {
      source  = "kreuzwerker/docker"
      version = "~> 3.0"
    }
  }
}

# Docker host: the Unix socket by default, see variables.tf
provider "docker" {
  host = var.docker_host
}

# Network shared by Jenkins, SonarQube, the API and monitoring
resource "docker_network" "cicd" {
  name = "cicd-network"
}

# Image built locally by Jenkins, tagged with the commit SHA
resource "docker_image" "sentiment" {
  name         = "sentiment-ai:${var.image_tag}"
  keep_locally = true
}

# Staging container
resource "docker_container" "sentiment_staging" {
  name    = var.container_name
  image   = docker_image.sentiment.image_id
  restart = "unless-stopped"

  networks_advanced {
    name = docker_network.cicd.name
  }

  ports {
    internal = 8000
    external = var.app_port
    ip       = "127.0.0.1"
  }

  env = [
    "ENV=staging",
    "LOG_LEVEL=INFO",
  ]

  healthcheck {
    test     = ["CMD", "python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=3)"]
    interval = "30s"
    timeout  = "10s"
    retries  = 3
  }
}