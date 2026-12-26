# The catalog on AWS

Terraform for `hashicorp/aws` 6.75 and later 6.x. **Nothing here has run against a real
organization.** The tests use a simulated provider, and some items were also tried with the real
provider against local stand-ins for AWS. [What a live test must prove](#what-a-live-test-must-prove)
lists what is left.

## Items

| Item | Tier | What it makes |
|---|---|---|
| [`names`](modules/names/README.md) | module | a resource name from the company's pattern |
| [`workload-role`](modules/workload-role/README.md) | module | an IAM role for an AWS service, inside the permissions boundary |
| [`object-store`](modules/object-store/README.md) | module | a private, versioned and encrypted S3 bucket |
| [`postgres`](modules/postgres/README.md) | module | RDS for PostgreSQL 17, private and encrypted |
| [`container-service`](modules/container-service/README.md) | module | an ECS Fargate service behind an internal load balancer |
| [`foundation`](solutions/foundation/README.md) | solution, factory only | the OUs and the company's own service control policies |
| [`account`](solutions/account/README.md) | solution, factory only | one environment's account, its guardrails and read access |
| [`boundary`](solutions/boundary/README.md) | solution, factory only | the state bucket, the deploy role, the permissions boundary, the trail and regional settings |
| [`api-postgres`](solutions/api-postgres/README.md) | solution | a container API with its own database |
| [`vm-backup`](solutions/vm-backup/README.md) | solution | a private Ubuntu VM with snapshots and backups |
| [`kubernetes-service`](solutions/kubernetes-service/README.md) | solution | a private EKS Auto Mode cluster, a workload's identity and a bucket |
| [`data-landing-zone`](blueprints/data-landing-zone/README.md) | blueprint | a landing bucket, a curated bucket, Glue databases and Athena workgroups |
| [`private-ai-docs`](blueprints/private-ai-docs/README.md) | blueprint | an app with a Bedrock knowledge base on S3 Vectors over its documents |

## What holds for every item

- **Sign-in.** No key or password is in Terraform: a database's password is made by RDS and kept in
  Secrets Manager. The pipeline signs in from GitHub as `factory-deploy`, and workloads use roles of
  their own. People get read access only.
- **Roles.** Every role that `boundary` or a team's item makes carries
  `factory-permissions-boundary`, and none that an app can name starts with `factory`.
- **What people can read.** Readers see resources, logs and metrics, but not the data or the Terraform
  state. So nothing secret belongs in a log. Auditors also see environment variables and start-up
  scripts, so nothing secret belongs there either. The [list](solutions/account/README.md#what-people-can-read)
  of what is denied can miss something.
- **Network.** The company owns it. No item makes one.
- **Names.** Never change `name` after the first run.
- **Removal.** Ask the platform team before you take an item out. The database, the VM and the
  cluster have protection, and `data-landing-zone` has a lock. A bucket is kept only while it holds
  something: an empty one is removed. A run that is refused may already have removed other things,
  also a bucket's settings. Each README says which.
- **Tags.** The boundary's tags come from the provider's `default_tags`. What EKS makes for a cluster
  does not carry them. Nothing in AWS enforces `required_tags`.
- **Partition.** `account` and `boundary` work in the commercial partition (`arn:aws`) only, not in
  GovCloud or China.

## What a live test must prove

Work from the top: later checks depend on earlier ones. Each line ends with the item it belongs to.
Its README says more, most often under "Not proven live". Where nothing is said about a failure, the
fix is not known.

Use a test organization and invented data. In every item's apply, also see that **a second plan shows
no change**.

### 1. The organization and first-time setup

- [ ] The organization has all features, and both policy types, `SERVICE_CONTROL_POLICY` and
  `S3_POLICY`, can be enabled on its root. (`foundation`, `account`)
- [ ] With IAM Identity Center enabled and `factory_state.region` its home region, `account` finds
  the instance. *If the plan stops:* set the home region in the company spec. (`account`)
- [ ] A company SCP above the factory's places that limits regions exempts `FactoryAdmin`, and
  `boundary` then succeeds. (`account`, `boundary`)
- [ ] The audit bucket's policy lets CloudTrail write from a new account. *If it does not:* the trail
  is refused and the run fails. (`boundary`)
- [ ] The company's shared subnets give out no public address by themselves and have no route to an
  internet gateway, or the network account sets VPC Block Public Access. (`account`)
- [ ] `foundation` makes the OUs and attaches nine company policies to one place. A policy moved
  between places, and `terraform state mv` for a renamed policy and place, leave no gap.
  (`foundation`)

### 2. The account, its admin role and the SCP

- [ ] The account is made with the role `FactoryAdmin`, and the factory can assume it. (`account`)
- [ ] AWS accepts the SCP, about 7,200 characters with 20 regions, and the S3 policy. (`account`)
- [ ] **First of the condition keys:** making a REST API in API Gateway as `PRIVATE` works, and any
  other type is refused, at creation and on a change (`apigateway:Request/EndpointType`). (`account`)
- [ ] Try every statement of [the SCP](solutions/account/README.md#what-the-scp-stops) with the case
  it stops and a case it lets through: each condition key must be sent by the calls it is meant
  for. `FactoryAdmin` is refused nothing; the account's root user is bound like anyone else. (`account`)
- [ ] See whether AWS sends the key when a public address is added to a network interface, when a
  single ECS task asks for one, and when an existing database or container service is made public.
  What stays open is as the README lists it. (`account`)
- [ ] The S3 policy blocks public access to a bucket, and an exception takes it off. (`account`)
- [ ] A failed change of a policy leaves `enforced_by` claiming nothing AWS never got. (`account`)
- [ ] Sign in as a `reader` and as an `auditor`. An object, the state, a DynamoDB item, a parameter,
  the code of a Lambda function and a search of a knowledge base are all refused, to the `reader`
  also the function's settings. Compare the lists in `access.tf` with the current text of
  `ReadOnlyAccess` and `SecurityAudit`. *If something is readable:* add its action to the list.
  (`account`)

### 3. The permissions boundary and the deploy role

Everything later runs as the role that `boundary` makes.

- [ ] AWS accepts `factory-permissions-boundary`, and `boundary` finishes and hands on both outputs.
  (`boundary`)
- [ ] A GitHub workflow with the expected `deploy_subject` signs in. Another branch, repository or
  environment, or a runner of one's own, is refused. (`boundary`)
- [ ] As `factory-deploy`, try each row of
  [what it cannot do](solutions/boundary/README.md#what-the-deploy-identity-can-and-cannot-do): all
  are refused. Making a role without the boundary is refused, and with it works. Joining a shared
  subnet and managing security groups work. (`boundary`)
- [ ] Run Terraform with the S3 backend as `factory-deploy`: the state is written, and the lock file
  `apps/terraform.tfstate.tflock` is made and deleted. (`boundary`)
- [ ] As `factory-deploy`, delete or overwrite the state: an old version brings it back by the
  [commands given](solutions/boundary/README.md#state-recovery). It cannot remove the old version
  itself. (`boundary`)
- [ ] The trail `factory-audit` delivers to the company's bucket, and neither `factory-deploy` nor
  the account's root user can stop, change or delete it, or make another of its name. (`boundary`,
  `account`)
- [ ] The settings of every region are on, VPC Block Public Access closes the default VPC, and
  `factory-deploy` cannot loosen them. (`boundary`, `account`)
- [ ] An exception and its end do what
  [the table](solutions/boundary/README.md#when-an-exception-starts-or-ends) says, the block on images
  included. (`boundary`)
- [ ] With an opt-in region that is off in `allowed_regions`, the apply fails there. *Then:* switch
  the region on, wait until it is `ENABLED`, and run again. (`boundary`)
- [ ] The trust of each role works: `bedrock`, `dlm`, `ecs-tasks` and `eks` send
  `aws:SourceAccount`, and `eks` and `pods.eks` may tag the session. (`workload-role`)

### 4. The network

With private subnets in two zones, shared with the account, and a way out through NAT or VPC
endpoints.

- [ ] The account can make load balancers, containers and databases in the shared subnets, with
  security groups of its own. (`container-service`, `postgres`)
- [ ] From the subnets and from `client_cidrs` the service answers. From elsewhere and from the
  internet it does not. (`container-service`)

### 5. Each example

#### [`api-postgres`](solutions/api-postgres/README.md)

- [ ] The internal load balancer passes the guardrails, on HTTP and, with `certificate_arn` and
  `hostname`, on HTTPS. Adding and taking away the certificate works as described.
  (`container-service`)
- [ ] A new version that never becomes healthy is rolled back within the 20 minutes the run waits,
  and the run fails. (`container-service`)
- [ ] An image from ECR in another account deploys once the repository's policy lets this account in.
  (`api-postgres`)
- [ ] The app reads the secret, which holds `username` and `password`, signs in over TLS, and signs in
  again after the password changes. A connection without TLS is refused. (`postgres`)
- [ ] A failed query's statement, details and context are not in the database's log, and see who can
  download that log. (`postgres`)
- [ ] A server that already runs takes the two log parameters only after a restart by hand.
  (`postgres`)
- [ ] Remove it by [the order given](modules/postgres/README.md#removing-it): the last snapshot is
  there. Out of order, the run stops at the database and the data is safe. *After a first start that
  failed half-way, if the next run wants to replace the server:* switch off its deletion protection
  and run again. (`postgres`)

#### [`vm-backup`](solutions/vm-backup/README.md)

- [ ] The image's parameter is there and the VM starts with no public address. A new role is ready by
  the time the backup selection and the snapshot policy use it. *If the first run fails there:* run
  it again. (`vm-backup`)
- [ ] Session Manager works with the account's parameters denied. (`vm-backup`)
- [ ] After the first night there is a recovery point and a snapshot, also where EC2 is switched off
  in the region's AWS Backup service settings, and a VM without the item's tag is not copied.
  (`vm-backup`)
- [ ] Restore from a backup and from a snapshot by the commands given. See whether the backup restore
  runs `cloud_init` again. (`vm-backup`)
- [ ] An expired backup is deleted, and the event names in the README are those AWS sends.
  (`vm-backup`)
- [ ] AWS refuses what the item counts on: ending a protected VM, deleting a vault that holds backups,
  deleting a locked backup, and a smaller disk. (`vm-backup`)

#### [`kubernetes-service`](solutions/kubernetes-service/README.md)

- [ ] **First:** Auto Mode makes nodes, volumes and internal load balancers under the permissions
  boundary and the guardrails. Its requests carry the load balancer's scheme and the volume's
  encryption where the guardrails look. (`kubernetes-service`, `boundary`, `account`)
- [ ] It works in shared subnets, load balancers included. EKS sends the account's ID when it takes
  on the cluster's role, and `AmazonEKSComputePolicy` lets that role pass the node role.
  (`kubernetes-service`)
- [ ] `FactoryAdmin` and the pipeline can make access entries. From a runner in `api_clients`, a
  role in `deployers` deploys into its namespace only. Note what `AmazonEKSEditPolicy` allows. A role
  that was deleted and made again must be taken out of `deployers` and put back.
  (`kubernetes-service`)
- [ ] A pod with the named namespace and service account reads and writes the bucket. Note what a
  `hostNetwork` or privileged pod reaches. (`kubernetes-service`)
- [ ] The rollback and support rules under
  [Kubernetes versions](solutions/kubernetes-service/README.md#kubernetes-versions) hold.
  (`kubernetes-service`)
- [ ] Remove it by the steps given. See that no volumes or load balancers are left.
  (`kubernetes-service`)

#### [`data-landing-zone`](blueprints/data-landing-zone/README.md)

- [ ] With one role in each list, ingest, load and query work, in Athena's console, drivers and
  Iceberg tables. Athena needs `glue:GetDatabase` on `default`. (`data-landing-zone`)
- [ ] A plain `CREATE TABLE AS SELECT` is refused, and nothing else Athena writes is. A reader lists
  no results but its own folder's. (`data-landing-zone`)
- [ ] With Lake Formation's defaults, IAM alone decides who uses the tables. A role takes the
  policies, and AWS does not delete a role that has one attached. (`data-landing-zone`)
- [ ] AWS refuses to delete the protected log group. Remove the item by the steps given.
  (`data-landing-zone`)

#### [`private-ai-docs`](blueprints/private-ai-docs/README.md)

- [ ] **First:** the `_sync` role's trust, which names the `default` schedule group, is accepted and
  a sync starts. *If not:* the run fails at the schedule, or no sync ever starts.
  (`private-ai-docs`)
- [ ] The region has S3 Vectors, knowledge bases and both models. Amazon's models need no
  enablement; others are enabled as the README says. (`private-ai-docs`)
- [ ] The knowledge base's role is enough to index, within the 30 seconds the item waits, and the app
  calls `Retrieve` and the model, by an ID and by a regional profile. A global profile is refused.
  Note which error each refusal gives. (`private-ai-docs`, `account`)
- [ ] New, changed and removed documents follow within the hour. A refused start is tried again, and
  `list-ingestion-jobs` shows a failed sync. (`private-ai-docs`)
- [ ] Only an identity in `ingest_identities` can load documents. A `reader` can't open one or search,
  and can list the sync jobs. (`private-ai-docs`)
- [ ] A change of `embedding_model` replaces the knowledge base and index, and the next sync reads
  every document again. (`private-ai-docs`)
- [ ] Remove it by the steps given, also while a sync runs. *If AWS answers with a conflict:* run again
  after the sync. (`private-ai-docs`)

### 6. What the modules add on their own

- [ ] A bucket with files refuses deletion after Terraform has taken off versioning, the lifecycle
  rules and the HTTPS rule. The public access block stays, and the next run sets the rest again.
  (`object-store`)
- [ ] A deleted file comes back within 30 days, and the archive class's size limit and minimum charge
  are as described. (`object-store`, `data-landing-zone`)
