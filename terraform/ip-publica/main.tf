# IP pública fija del proyecto — Estudiante A (Fase 5)
# Raíz de Terraform APARTE, con su propio estado: esta IP sobrevive a los "make tf-destroy" de la
# infraestructura principal (../), que solo la asocia a la EC2 de la VPN en cada apply.
# Por qué: los NS de examenpaas.tech en name.com (registros glue ns1/ns2) y el "remote" de los .ovpn
# apuntan a esta IP. Cambiar los NS tarda hasta 48 h en propagarse: se hace UNA vez.
# Uso:  make ip-fija        (una sola vez; costo ~USD 0,005/h, también mientras no está asociada)
#       make ip-fija-borrar (después de la defensa)

terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0, < 7.0"
    }
  }
}

variable "region" {
  type    = string
  default = "us-east-2"
}

variable "perfil_aws" {
  type    = string
  default = "examen-paas"
}

provider "aws" {
  region  = var.region
  profile = var.perfil_aws
  default_tags {
    tags = {
      Proyecto      = "examen-paas"
      Curso         = "PaaS II-2026"
      Responsable   = "Estudiante A"
      GestionadoPor = "terraform"
    }
  }
}

resource "aws_eip" "publica" {
  domain = "vpc"
  # ../main.tf la encuentra por esta etiqueta (data "aws_eip")
  # Destruirla cambia la IP y obliga a repetir el cambio de NS en name.com
  tags = { Name = "examen-paas-publica" }
}

output "ip_publica" {
  description = "IP fija: glue de ns1/ns2.examenpaas.tech en name.com y registro A de cms"
  value       = aws_eip.publica.public_ip
}
