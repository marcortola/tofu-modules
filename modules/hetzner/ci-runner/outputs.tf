output "server_ip" {
  description = "Public IPv4 address, the host ci-runner-host connects to"
  value       = hcloud_server.server.ipv4_address
}
