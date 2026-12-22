# private-endpoint

Gives one Azure service a private address in a subnet of the company network.

| Input | Meaning |
|---|---|
| `context`, `resource_group` | where it is made |
| `name` | name of the endpoint, used as it is |
| `target_id` | resource ID of the service |
| `subresource` | which part of it, such as `blob` |
| `zone` | name of the DNS zone for that part, such as `privatelink.blob.core.windows.net` |
| `subnet_id` | the subnet the address comes from |
| `private_dns_zones` | map of zone name to resource ID. Default `{}` |

Output: `private_ip`.

## DNS

**This module never creates a DNS zone.** Two zones of one name would fight over the same
records, so the zones are the company's.

- If `private_dns_zones` holds `zone`, the endpoint registers its address there. Terraform keeps
  that registration as given: another zone added by hand or by a policy is removed at the next
  apply, and a new ID in `private_dns_zones` is applied.
- If not, the company's own automation has to register it, for example through Azure Policy.
  Terraform leaves alone what that automation adds. Until the address is registered, the
  service's name does not resolve to it.

**Switching between the two replaces the endpoint.** Adding `zone` to `private_dns_zones`, or
removing it, destroys the endpoint and then makes a new one. The service cannot be reached over
the private network for that short time, and the address may change.

The zone is often in another subscription, such as the network team's. Registering there needs
rights on the zone that the deploy identity does not get from this boundary: the network team has
to grant them. The network team also links each zone to the network.

This module only adds a private address. Turning public access to the service off is up to the
item that makes the service.

Not proven live: the registration in a zone of another subscription and which rights it needs, that
a policy's registration stays through later applies, and the switch between the two.
