# Salidas — Estudiante A

output "ami_ubuntu" {
  description = "AMI de Ubuntu 24.04 encontrada (prueba de humo de la Fase 0)"
  value       = data.aws_ami.ubuntu.id
}

output "ip_publica" {
  description = "IP fija (terraform/ip-publica) asociada a la EC2: NS y registro A de examenpaas.tech y 'remote' de los .ovpn"
  value       = data.aws_eip.publica.public_ip
}

output "ssh" {
  description = "Comando para entrar a la EC2"
  value       = "ssh -i ${pathexpand(trimsuffix(var.ruta_llave_publica, ".pub"))} ubuntu@${data.aws_eip.publica.public_ip}"
}

output "ad_ip_privada" {
  description = "IP privada del AD (solo alcanzable por la VPN): RDP y LDAP 389"
  value       = var.crear_ad ? aws_instance.ad[0].private_ip : null
}
