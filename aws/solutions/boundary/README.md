# boundary

What goes inside an app environment's account: a bucket for the team's Terraform state, the role the
team's pipeline signs in as, the audit trail, and the account's own settings that match its
guardrails. The factory runs it as `FactoryAdmin`, after `account`; teams do not.

| Input | Meaning |
|---|---|
| `boundary` | `id`, `app`, `env`, `region`, `place` and `cloud_id`, the account ID |
| `deploy_subject` | the one GitHub token subject that may sign in, in full |
| `guardrails` | the value of each guardrail, exceptions already applied |
| `log_destination` | ARN of the bucket for audit logs, with `/<prefix>` if wanted. `null` when `audit_logs` is `local` |
| `state_bucket` | name of the state bucket |
| `tags` | tags of the boundary. The provider's `default_tags` apply them |
| `network` | not used here: the company shares its subnets with the account, and the pipeline may join them |

| Output | Meaning |
|---|---|
| `state` | `{bucket, prefix = "apps/", region}` |
| `deploy_identity` | `{deploy_as, auth = "oidc"}`: the ARN of `factory-deploy` |

The pipeline gets its rights last, so if a first run fails before that, `factory-deploy` can do nothing.

The outputs change only when a run has finished everything: every limit, setting and protection. After
a first run that fails there are none. After a later one they stay as the last complete run left them,
and so look the same as after a good one. **So the pipeline must not publish a handoff after a failed
apply.** Apply again first.

**Nothing here is proven live.** How AWS treats each action and condition key comes from its
documentation, partly from memory. Try it in a test account first.

## What it creates

- The state bucket: versioned, encrypted with S3 keys (SSE-S3), private, no plain HTTP. It has
  `prevent_destroy`.
- The GitHub sign-in provider, and the role `factory-deploy`, which trusts it for `deploy_subject`
  alone, compared with `StringEquals`.
- The policy `factory-permissions-boundary`. `factory-deploy` carries it, and so must every role made
  in the account. It has `prevent_destroy`.
- With `log_destination`, the trail `factory-audit`: every region, global services, log file
  validation.
- In the 17 regions that are on in every account, and in each allowed one, the settings
  [below](#settings-in-every-region).

## What the deploy identity can and cannot do

`factory-deploy` has `AdministratorAccess`, less the statements below. They are explicit denies, which
no other policy can undo. They are in the permissions boundary, so they bind every role the team makes,
and once more on `factory-deploy` itself.

| Statement | Denies |
|---|---|
| `Factory` | everything but reading on `FactoryAdmin`, `factory-deploy`, the policy `factory-permissions-boundary` and the GitHub sign-in provider: change, assume, pass, new policy versions. The same for administrator roles that AWS or the company may add: `stacksets-exec-*`, `AWSCloudFormationStackSetExecutionRole`, `AWSControlTowerExecution`, `AWSAFTExecution`, `AWSAFTService`, `OrganizationAccountAccessRole`, and every role under the path `/company/` |
| `RoleLimits` | making a role or user without this permissions boundary, giving one another boundary, and adding rights to one that does not carry it |
| `RoleLimitsRemoval` | taking a permissions boundary off |
| `State` | everything on the state bucket but reading, listing, `s3:PutObject` and `s3:DeleteObject` |
| `Trail` | changing or stopping `factory-audit`, or making one of that name |
| `Account` | leaving the organization, closing the account, switching regions, changing the account's contacts |
| `Network` | making or changing VPCs, subnets, routes, gateways, VPNs, peerings, network ACLs and VPC Block Public Access, or connecting a VPC to a network outside it through Cloud WAN or VPC Lattice. Joining a subnet and managing security groups stay possible |
| `Guardrails` | loosening the settings below, each only while its guardrail is in force |

The service control policy of `account` protects the first and the trail a second time.

Still possible, so know it:

- **Open the account to others.** The team can make a role that trusts anyone, another account or any
  GitHub repository. Whoever takes it is bound by the same limits, but can use everything the team has.
- **Reach other accounts** whose own policies let this account or the whole organization in.
- **Use a company role indirectly.** If the company puts a function or a server with its own role into
  the account, the team can change that code and so act as that role. Give such roles
  `factory-permissions-boundary` too, or keep them out.
- **Change the trust of a company role** that is neither named above nor under `/company/`. **So give
  every role the company itself puts into the account the path `/company/`.** The team can neither
  change, assume or pass a role there, nor make one.
- **Service-linked roles.** The team can have AWS make them. Neither the permissions boundary nor a
  service control policy binds them. AWS fixes what they can do, and only its service can use them. The
  state bucket's own policy binds them too.
- **Make VPC endpoints**, also gateway endpoints, which add a route to a route table of the account's
  own VPCs. The company's shared route tables are out of reach.
- **Spend money**: large machines, reserved capacity, domains. Set a budget alert.
- **Read state** from any workload the team gives S3 rights, and damage it. See the next section.

Every item must give each role the boundary at creation, or AWS refuses it.

## State recovery

State lives at `apps/terraform.tfstate`; the lock is `apps/terraform.tfstate.tflock` beside it.

- An overwritten or deleted object stays as an old version for 90 days, however many follow it.
- `factory-deploy` can hide an object behind a delete marker, but cannot remove an old version or
  change versioning, the lifecycle rule or the bucket's policy.
- The bucket's own policy says the same to everyone but `FactoryAdmin`. So it also holds for requests
  through an S3 access point, and for roles without the permissions boundary.
- The account's root user can always replace a bucket policy, AWS says.

To bring back an older state, list the versions and copy the good one over the present:

```sh
aws s3api list-object-versions --bucket <bucket> --prefix apps/terraform.tfstate
aws s3api copy-object --bucket <bucket> --key apps/terraform.tfstate \
  --copy-source '<bucket>/apps/terraform.tfstate?versionId=<version>'
```

## Audit logs

The bucket is the company's, in another account, and its policy must let CloudTrail write there from
this account. Without that the trail is refused and the run fails. Files land under
`<prefix>/AWSLogs/<account ID>/`, so accounts can share a bucket and prefix.

## Settings in every region

They cover every region that is on in all accounts, 17 of them, whether allowed or not, and every other
region in `allowed_regions`. So a region taken out of the list opens nothing there.

| Guardrail | Setting | Value |
|---|---|---|
| `public_ip` `denied` | VPC Block Public Access | `block-bidirectional` |
| `encryption_at_rest` `required` | EBS encryption by default | on |
| `public_storage` `denied` | block on public EBS snapshots | `block-all-sharing` |
| `public_storage` `denied` | block on public machine images (AMIs) | `block-new-sharing`, the only mode there is |

VPC Block Public Access does not reach the subnets the company shares: those follow the account that
owns them.

The service control policy of `account` exempts `FactoryAdmin` from the limit on regions. **A company
policy on an OU above that limits regions must exempt it too**, or the run fails.

**A region that must be switched on first** (opt-in, such as `ap-east-1`) and is not: the plan passes,
the apply fails there, most likely with `AuthFailure` or `OptInRequired`. On a first run the pipeline
then has no rights yet. On a later run it keeps those it has. Switch the region on, wait until it is
`ENABLED`, and run again. Only the management account or `FactoryAdmin` can:

```sh
aws account enable-region --region-name ap-east-1
aws account get-region-opt-status --region-name ap-east-1
```

### When an exception starts or ends

An exception makes nothing; it takes the setting off at the next run of `boundary`. Its end puts the
setting back at the next run. Until then the old one stays.

| Setting | When the exception starts | When it ends |
|---|---|---|
| VPC Block Public Access | set to `off` | existing traffic through the account's own internet gateways stops at once |
| EBS encryption by default | off. Encrypted volumes stay so | on for new volumes. Unencrypted ones stay unencrypted |
| public snapshots | unblocked. Snapshots shared publicly before the block become public again | all closed, also those made public meanwhile |
| public images | **stays blocked**: Terraform only forgets it. The team may lift it itself, with `ec2:DisableImageBlockPublicAccess` | no new ones. **Images made public meanwhile stay public**: look for them |

Run `account` first in both cases, then `boundary`.

For a region that must be switched on first, and only for those:

- **Added to `allowed_regions`**, it is open from the run of `account` until that of `boundary`. Its
  default VPC is not closed in between.
- **Taken away**, it loses all settings but the block on images, though what was made there stays and
  may be reachable again. Empty the region first.

## Changes and removal

- A changed limit is a new version of the policy, at once for every role that carries it.
- A changed `state_bucket` stops the plan: the state would be lost.
- Removing the module block goes around `prevent_destroy`. AWS then refuses to delete a bucket that
  holds state, but the trail, the settings and the pipeline's role do go. Never remove it while the
  account is in use.

## Limits

- The policies are about 3,500 characters. AWS allows 6,144, and the tests stop at 5,000.
- `public_storage` does not cover public RDS snapshots, SSM documents or public ECR.
- Only the commercial partition (`arn:aws`), not GovCloud or China.
