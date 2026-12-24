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

A first run that fails before every policy is attached hands on none of them. If a later run fails to
change a policy, `enforced_by` keeps what it said before: a guardrail AWS never got is not claimed.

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
  group. They come after the policies, so nobody gets in before the guardrails hold and data is
  denied.

| Role | AWS managed policy |
|---|---|
| `reader` | `ReadOnlyAccess`, less the data: see [What people can read](#what-people-can-read) |
| `auditor` | `SecurityAudit`, less the data too |
| `billing_reader` | `AWSBillingReadOnlyAccess` |

## What people can read

A `reader` or `auditor` sees resources and their settings, never the data inside them, nor the
Terraform state. Both AWS policies read more than that, so an inline policy on the permission set
denies it. `data_reads` and `settings_reads` in `access.tf` are the full lists.

| Denied | Examples |
|---|---|
| Objects | every object and version in every S3 bucket, the state bucket included; Glacier |
| Databases and queries | DynamoDB items and streams, OpenSearch documents, partitions and column statistics in Glue, results of Athena, Redshift Data and Timestream |
| Messages and workflows | SQS, Kinesis and Kafka records; what goes in and out of a Step Functions run |
| Disks and screens | blocks of EBS snapshots, screenshots of instances |
| Secrets | Secrets Manager, SSM parameter values, output of SSM commands, Windows passwords, API keys |
| Code and images | Lambda code and layers, ECR layers, CodeCommit files, packages |
| People and AI services | Cognito users, device positions, transcripts, what agents remember, searches of a knowledge base |
| Environment and start-up scripts, to a `reader` only | see below |

AWS shows environment variables and user data only with the rest of a resource's settings, so these
are hidden from a `reader` whole: Lambda functions and their configuration, ECS task definitions,
launch templates, CodeBuild projects and builds, Batch job definitions, Elastic Beanstalk settings.
The console's list of Lambda functions stays empty for them.

**An `auditor` does see environment variables and start-up scripts**, because checking settings is
their job. So secrets belong in Secrets Manager, never in an environment variable or a script. The
code of a function stays hidden from both.

Still visible:

- **Logs and metrics**, because teams need them to run their app. An app that logs data shows it to
  every reader. So do database logs, the console output of an instance, traces and CloudTrail.
- names, tags and descriptions, the names of objects in a bucket included
- settings that repeat a value, such as a CloudFormation template or parameter, or a copy in AWS
  Config. Keep secrets in Secrets Manager
- billing, for a `billing_reader`. Its policy has no denial

**This is a list of what is denied, so it can miss something.** AWS adds services and actions to both
policies without notice. The lists were made from public write-ups and from memory, not from the text of
the two policies. So:

- before the first real use, sign in as a `reader` and as an `auditor` in a test account, and try to
  read an object, the state, a DynamoDB item, a parameter and the code of a Lambda function. Each must
  be refused, and to the `reader` also the function's settings
- once a year, and when a team starts to use a new service, compare the lists with the current text of
  both policies

## What the SCP stops

Every statement is a deny with one exemption: the role `FactoryAdmin` of this account. The account's
root user is bound like anyone else.

| Statement | When | Stops |
|---|---|---|
| `Regions` | always | every action outside `allowed_regions`, global services aside |
| `RegionsKey`, `RegionsSecret` | always | copying a KMS key or a secret to a region outside `allowed_regions` |
| `Factory` | always | leaving the organization, accepting an invitation to another, closing the account from inside, switching regions on or off |
| `FactoryRoles` | always | everything but reading on `FactoryAdmin`, `factory-deploy`, the policy `factory-permissions-boundary` and the GitHub sign-in provider: change, delete, assume, pass |
| `PublicIp` | `public_ip` is `denied` | making, receiving or associating an Elastic IP; NAT gateways; attaching an internet gateway; making a default VPC; loosening VPC Block Public Access; CloudFront distributions; Lambda function URLs; Global Accelerator; Lightsail |
| `PublicIpInterface` | same | starting an instance that asks for a public address. Adding one to a network interface later only if AWS sends the key there, which is not confirmed |
| `PublicIpDefault` | same | a load balancer, of either API, that does not ask to be `internal`; an EKS cluster that does not switch its public endpoint off |
| `PublicIpCluster` | same | switching a cluster's public endpoint on |
| `PublicIpDatabase` | same | an RDS or Aurora instance marked public |
| `PublicIpTask` | same | ECS services with a public address. Single tasks only if AWS sends the key there, which is not confirmed |
| `PublicIpApi` | same | HTTP and WebSocket APIs in API Gateway, which cannot be private |
| `PublicIpRestApi`, `PublicIpRestApiChange` | same | a REST API in API Gateway that does not ask to be `PRIVATE`, or is changed to another type |
| `Keys` | `identity_keys` is `denied` | IAM users, access keys, console passwords, service-specific credentials, signing certificates |
| `Encryption` | `encryption_at_rest` is `required` | making or attaching an unencrypted EBS volume, also with an instance |
| `EncryptionDatabase`, `EncryptionCluster` | same | an RDS instance or Aurora, RDS, DocumentDB or Neptune cluster without encryption |
| `EncryptionDefault` | same | an EFS file system without encryption; switching off default EBS encryption |
| `Trail` | `audit_logs` is `central` | stopping, changing, deleting or pre-empting the trail `factory-audit` |

Some calls must say what they want, because AWS's default is the unsafe one or because it is not
known what AWS checks when they do not. Set, in every item: `internal` on load balancers, `PRIVATE` on REST APIs,
`endpoint_public_access = false` on clusters, `encrypted = true` on volumes and file systems, and
`storage_encrypted = true` on databases and clusters.

`required_tags` is enforced by nothing in AWS, so it is `pipeline`. So is any guardrail whose value
restricts nothing.

## What stays open

**A public website needs a `public_ip` exception.**

The default VPC is the weak point: a new account has one in every region, with subnets that hand out
public addresses, and an instance that names no subnet goes there. The SCP does not stop that
launch. What does is **VPC Block Public Access, which `boundary` switches on** in every allowed
region. It cuts the account's own VPCs off from internet gateways in both directions, also for what
AWS starts under its own roles and for IPv6. The SCP only keeps anyone from loosening it. Until
`boundary` has run, nothing blocks the default VPC; until then nobody has write access either.

It does not reach the subnets the company shares: those follow the setting of the account that owns
them. So **the company switches off automatic public addresses on every subnet it shares**, and
shares none with a route to an internet gateway, or sets VPC Block Public Access in its network
account.

Still open with `public_ip` `denied`:

- a public address, without a way in, on an instance that did not ask for one. Asking is refused;
  leaving the choice to the subnet is not
- Redshift, MSK, OpenSearch, Amazon MQ and other services with a public option of their own. Those
  that live outside a VPC are not reached by VPC Block Public Access either
- making an existing database or container service public, if AWS does not send the key there. Only
  creating them is documented. In the account's own VPCs, VPC Block Public Access still covers it
- anything made public before the guardrail applied, such as while an exception was in force

The API Gateway key, `apigateway:Request/EndpointType`, comes from AWS's service reference and is not
proven live.

Other guardrails:

- `allowed_regions`: global services work everywhere, and CloudFront caches worldwide. A call in an
  allowed region can still copy data out: DynamoDB global tables, ECR replication, and, if
  `us-east-1` is allowed, a bucket created through its endpoint for another region.
  - Some things need `us-east-1` to be allowed: a certificate for CloudFront, and some billing
    services, such as Savings Plans, Cost Optimization Hub and consolidated billing. Without it a
    `billing_reader` does not see those.
  - Bedrock's cross-region inference works only if every region it may use is allowed. Its global
    profiles never do.
- `public_storage`: S3, and EBS snapshots and AMIs, set by `boundary`. Not public RDS snapshots or ECR.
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

- The SCP is about 7,200 characters with 20 regions. AWS allows 10,240, and ten SCPs on an account.
  Its tests stop at 8,000.
- A company SCP on an OU above also binds `FactoryAdmin`. Exempt it there.
- Permission set names carry only 6 characters of a hash. Two boundaries that share them make the
  second apply fail; it never changes the first.
- Only the commercial partition (`arn:aws`), not GovCloud or China.
