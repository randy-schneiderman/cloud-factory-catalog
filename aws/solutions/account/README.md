# account

One app environment's AWS account: created in its OU, with its guardrails attached, and readable
by the groups in `access`. The factory runs it; teams do not. `boundary` fills the account
afterwards.

| Input | Meaning |
|---|---|
| `boundary` | `id`, `app`, `env`, `region`, `place`, `place_id` (the OU) and `email`, the account's own address |
| `access` | `{group_id, role}`: Identity Center groups with `reader`, `auditor` or `billing_reader` |
| `guardrails` | the value of each guardrail, exceptions already applied |
| `tags` | tags of the boundary. The provider's `default_tags` apply them |
| `org`, `log_destination`, `network` | not used here |

| Output | Meaning |
|---|---|
| `cloud_id` | the account ID |
| `admin_role` | `arn:aws:iam::<cloud_id>:role/FactoryAdmin`, the role the factory assumes |
| `enforced_by` | `cloud` or `pipeline` for each guardrail |

All three are `null` until every policy is attached, so a run that failed halfway hands nothing on.

**Nothing here is proven live.** How AWS treats each action and condition key comes from its
documentation and from other people's reports. Try every statement in a test account first.

## First-time setup

- Enable both policy types on the organization root, once:

  ```sh
  aws organizations enable-policy-type --root-id <root ID> --policy-type SERVICE_CONTROL_POLICY
  aws organizations enable-policy-type --root-id <root ID> --policy-type S3_POLICY
  ```

- Enable IAM Identity Center for the organization. The provider's region, `factory_state.region`,
  must be its home region, or the plan stops.

## What it creates

- The account, named by the boundary ID, with the role `FactoryAdmin`.
- One service control policy (SCP), `factory-<boundary ID>`, on that account.
- With `public_storage` `denied`, one S3 policy, `factory-<boundary ID>-storage`, on that account.
- For each role in `access`, a permission set `<role>-<6 characters>`, and an assignment for each
  group. They come after the policies, so nobody gets in before the guardrails hold.

| Role | AWS managed policy |
|---|---|
| `reader` | `ReadOnlyAccess`. It can read the content of buckets, the state bucket included |
| `auditor` | `SecurityAudit` |
| `billing_reader` | `AWSBillingReadOnlyAccess` |

## What the SCP stops

Every statement is a deny with one exemption: the role `FactoryAdmin` of this account. The account's
root user is bound like anyone else.

| Statement | When | Stops |
|---|---|---|
| `Regions` | always | every action outside `allowed_regions`, global services aside |
| `Factory` | always | leaving the organization, accepting an invitation to another, closing the account from inside |
| `FactoryRoles` | always | everything but reading on `FactoryAdmin`, `factory-deploy`, the policy `factory-permissions-boundary` and the GitHub sign-in provider: change, delete, assume, pass |
| `PublicIp` | `public_ip` is `denied` | making, receiving or associating an Elastic IP; NAT gateways; CloudFront distributions; Lambda function URLs; Global Accelerator; Lightsail |
| `PublicIpInterface` | same | starting an instance with a public address, or adding one to a network interface |
| `PublicIpDefault` | same | a load balancer, of either API, that does not ask to be `internal`; an EKS cluster that does not switch its public endpoint off |
| `PublicIpCluster` | same | switching a cluster's public endpoint on |
| `PublicIpDatabase` | same | an RDS or Aurora instance marked public |
| `PublicIpTask` | same | ECS services and tasks with a public address |
| `Keys` | `identity_keys` is `denied` | IAM users, access keys, service-specific credentials, signing certificates |
| `Encryption` | `encryption_at_rest` is `required` | making or attaching an unencrypted EBS volume, also with an instance |
| `EncryptionDatabase`, `EncryptionCluster` | same | an RDS instance or Aurora, RDS, DocumentDB or Neptune cluster without encryption |
| `EncryptionDefault` | same | an EFS file system without encryption; switching off default EBS encryption |
| `Trail` | `audit_logs` is `central` | stopping, changing, deleting or pre-empting the trail `factory-audit` |

Some calls must say what they want, because AWS's default is the unsafe one or because it is not
known what AWS checks when they do not. Set, in every item: `internal` on load balancers,
`endpoint_public_access = false` on clusters, `encrypted = true` on volumes and file systems, and
`storage_encrypted = true` on databases and clusters.

`required_tags` is enforced by nothing in AWS, so it is `pipeline`. So is any guardrail whose value
restricts nothing.

## What stays open

**A public website needs a `public_ip` exception.** Without one, these are not stopped:

- API Gateway, and other services whose endpoints are public by nature
- a public address given by a subnet that assigns them, when the request does not say. Switch that
  off on every shared subnet
- instances that AWS starts under its own service-linked roles, which no SCP binds: Auto Scaling
  groups, EC2 fleets, spot requests. AWS checks the caller when a group is made, but a launch
  template may change later
- IPv6 addresses, which are public by nature
- RDS changes for which AWS does not send `rds:PubliclyAccessible`. It is documented for creating
  an instance; for others it is not confirmed. The same goes for `ModifyNetworkInterfaceAttribute`,
  and for ECS calls other than `CreateService`
- Redshift, MSK, OpenSearch, Amazon MQ and other services with a public option of their own
- anything made public before the guardrail applied, such as while an exception was in force

A public address is of no use in a subnet without a route to an internet gateway. The company owns
the network, so that is the stronger control.

Other guardrails:

- `allowed_regions`: global services work everywhere, and CloudFront caches worldwide. A call in an
  allowed region can still copy data out: DynamoDB global tables, replicas of secrets and KMS keys,
  ECR replication, and, if `us-east-1` is allowed, a bucket created through its endpoint for
  another region. A certificate for CloudFront needs `us-east-1` to be allowed. Bedrock's
  cross-region inference works only if every region it may use is allowed; its global profiles
  never do.
- `public_storage`: S3 only. Not public EBS or RDS snapshots, AMIs or public ECR.
- `identity_keys`: users and keys that already exist keep working. Not IAM Roles Anywhere.
- `encryption_at_rest`: not Redshift, ElastiCache or OpenSearch, nor a database restored from an
  unencrypted snapshot or from S3. S3, DynamoDB and FSx always encrypt.
- `audit_logs`: not the bucket the trail writes to. That is the company's, outside this account.
- `FactoryAdmin` is bound by nothing here. Who may assume it is decided in the management account.
- An SCP binds only this account's own users and roles. A resource policy may still let in someone
  from outside.

## Changes and removal

- **A changed guardrail** updates the SCP in place, so it never comes off the account. An exception
  for `public_storage` takes the S3 policy off; its end attaches it again.
- **The account is never destroyed or replaced by a plan.** It has `prevent_destroy`. So its email
  cannot be changed here: the plan stops.
- **Removing the module block, or the whole root, goes around that**, because the protection leaves
  with the block. Terraform then takes away people's access and the S3 policy, and tries to remove
  the account from the organization. It does not close it. The SCP is never deleted or detached
  (`skip_destroy`), so it stays for as long as the account is in the organization. Never remove the
  block: to retire an account, close it in the management account first.
- Because of `skip_destroy`, an SCP left behind must be deleted by hand before one of the same name
  can be made.

## Limits

- The SCP is about 5,050 characters with 20 regions. AWS allows 10,240, and ten SCPs on an account.
- A company SCP on an OU above also binds `FactoryAdmin`. Exempt it there.
- Permission set names carry only 6 characters of a hash. Two boundaries that share them make the
  second apply fail; it never changes the first.
- Only the commercial partition (`arn:aws`), not GovCloud or China.
