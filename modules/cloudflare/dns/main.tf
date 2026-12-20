provider "cloudflare" {
  api_token = var.token
}

data "cloudflare_zone" "zone" {
  filter = {
    name = var.zone
  }
}

locals {
  # Cloudflare stores a record's fully qualified name, v4 state holds it, and provider v5
  # renames a record in place when its configured name differs. The names v2 accepts
  # (`@` or an empty name, the zone itself, a short or multi-label name, or a name already
  # under the zone) are expanded to that fully qualified name, so the move from
  # cloudflare_record keeps every record as it is.
  record_names = {
    for key, record in var.records : key => (
      contains(["", "@", var.zone], record.name) ? var.zone :
      endswith(record.name, ".${var.zone}") ? record.name :
      "${record.name}.${var.zone}"
    )
  }
}

resource "cloudflare_dns_record" "dns_record" {
  for_each = var.records

  zone_id  = data.cloudflare_zone.zone.id
  name     = local.record_names[each.key]
  content  = each.value.value
  type     = each.value.type
  ttl      = coalesce(each.value.ttl, 1) # v5 requires ttl; 1 (automatic) is what Cloudflare gives a record created without one
  proxied  = each.value.proxied
  priority = each.value.priority
}

# Provider v5 renamed cloudflare_record and moves its state; kept for every v2.0.0 user.
moved {
  from = cloudflare_record.dns_record
  to   = cloudflare_dns_record.dns_record
}
