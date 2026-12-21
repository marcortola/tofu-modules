output "custom_entrypoint_id" {
  description = "Id of the zone's custom rules entrypoint ruleset, or null while no custom rule applies"
  value       = one(cloudflare_ruleset.custom[*].id)
}

output "managed_entrypoint_id" {
  description = "Id of the zone's managed rules entrypoint ruleset"
  value       = cloudflare_ruleset.managed.id
}
