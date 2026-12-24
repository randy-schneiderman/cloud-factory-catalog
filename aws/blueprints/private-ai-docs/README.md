# aws/private-ai-docs

An app that answers questions about your own documents. The app runs on ECS Fargate behind an internal
load balancer and calls Amazon Bedrock models. The documents are in a private S3 bucket, and the search
index is in PostgreSQL with `pgvector`. The app and the database are on the company network only.

**You bring the app.** The item gives you the parts. Reading the documents, embedding and searching them and
prompting the model are the work of your image.

| Setting | Meaning | Default |
|---|---|---|
| `image` | your app's container image, for x86-64 | required |
| `model` | aws only: the Bedrock model that answers. See [Choosing a model](#choosing-a-model) | required |
| `embedding_model` | aws only: the Bedrock model that makes the index | `amazon.titan-embed-text-v2:0` |
| `ingest_identities` | aws only: ARNs of the IAM roles that may read, add, replace and delete documents | `[]`: none |
| `name` | keeps two uses in one boundary apart. [Never change it](#changing-it-later) | `docs` |
| `port`, `health_path` | where your app listens, and the path that answers when it is healthy | `8080`, `/health` |
| `variables` | your app's environment variables. Never a secret | `{}` |
| `size` | `small`, `medium` or `large`, for the app and the database | `small` |
| `certificate_arn`, `hostname` | aws only: for HTTPS, both or neither | none: HTTP |
| `client_cidrs` | aws only: private IPv4 ranges that may call, beside the network's own subnets | `[]` |

| Output | Meaning |
|---|---|
| `url` | the app's address |
| `documents_storage` | name of the documents bucket |
| `service_identity` | ARN of the role the app runs as |

Built from [`container-service`](../../modules/container-service/README.md),
[`object-store`](../../modules/object-store/README.md), [`postgres`](../../modules/postgres/README.md)
and `names`. Their READMEs have the details.

The database keeps **7 days of backups and has no standby**, and no setting changes that: the index can be
made again from the documents. Whatever else your app keeps there has only that protection.

## What the app gets

`variables` may hold none of these.

| Variable | Value |
|---|---|
| `MODEL`, `EMBEDDING_MODEL` | the two settings |
| `AWS_REGION`, `AWS_DEFAULT_REGION` | the boundary's region |
| `DOCUMENTS_STORAGE` | name of the documents bucket |
| `DATABASE_HOST`, `DATABASE_NAME`, `DATABASE_USER` | the database, on port 5432 with TLS |
| `DATABASE_AUTH` | `secret` |
| `DATABASE_SECRET` | ARN of the secret with the password. It is JSON with `username` and `password` |
| `SEARCH_ENDPOINT` | the same as `DATABASE_HOST` |

**The database's password changes every 7 days**: read the secret again when signing in fails.

The app's role may do this and nothing else:

| Action | On |
|---|---|
| `secretsmanager:GetSecretValue` | the database's secret |
| `s3:ListBucket`, `s3:GetObject` | the documents bucket |
| `bedrock:InvokeModel`, `bedrock:InvokeModelWithResponseStream` | the two models named, or the two inference profiles and, only through those, their models in the allowed regions |

## Choosing a model

Models are retired, so take the names from `MODEL` and `EMBEDDING_MODEL`: a new model is then a change of
a setting. AWS announces most ends about 6 months ahead, some only 45 days; the model's page in the
Bedrock guide has the date. After it every call fails.

| `model` | Example | Works |
|---|---|---|
| ID of a model | `amazon.nova-lite-v1:0` | if the boundary's region serves it directly ("on demand") |
| ID of a regional inference profile | `us.amazon.nova-lite-v1:0` | if `allowed_regions` holds **every** region the profile uses |
| ID of a global inference profile | `global.` in front | **never**. It may run anywhere in the world, so the account's guardrails refuse it, and so does the plan |

Many newer models have no on-demand use in a region, only a profile. The prompt then goes to any region of
the profile. If one of its regions is not allowed, calls fail with `AccessDeniedException`, perhaps not
every time. The ways out: another model, or the platform team allows the other regions.

Anyone with the factory's read access can look:

```sh
aws bedrock list-foundation-models --region <region> --by-inference-type ON_DEMAND \
  --query 'modelSummaries[].modelId'
aws bedrock list-inference-profiles --region <region> --query 'inferenceProfileSummaries[].inferenceProfileId'
aws bedrock get-inference-profile --region <region> --inference-profile-identifier <id> --query 'models[].modelArn'
```

The last one lists the regions, in the ARNs. A profile of your own, an ARN, or a bought capacity is not
supported.

### Model access in a new account

| Model of | Before the first call |
|---|---|
| Amazon, and others that AWS does not sell through its Marketplace, such as Meta and Mistral AI | nothing |
| a seller in AWS Marketplace | someone with Marketplace rights calls the model once in this account. That subscribes the account, which takes some minutes |
| Anthropic | the same, and before it a form about the use case: once for the account, or once in the organization's management account for all |

**The platform team does it**, as `FactoryAdmin`. The app's role has no Marketplace rights on purpose, since
subscribing accepts terms and prices, and people have read access only. Without it the app's calls fail
with `AccessDeniedException`. Do it again for each new model.

### Calling it

Use the `Converse` or `InvokeModel` API of `bedrock-runtime` with an AWS SDK, whole or streamed, and no
keys. Refused: the `bedrock-mantle` endpoint, knowledge bases, agents, Bedrock Guardrails, batch jobs,
tuning and listing models. A few models are served only by `bedrock-mantle` and can't be used.

- On `ThrottlingException` (429) wait longer each time and try again. A new account's quotas can be low;
  the platform team asks AWS for more.
- Tokens are billed and nothing here caps the cost. Limit the length of answers, and ask the platform team
  for a budget alert, which warns and stops nothing.
- The load balancer closes a request in which nothing is sent for 60 seconds. Stream long answers.

## Documents

The app only reads them. **The bucket starts empty, and a team can load it only through a role that it names
in `ingest_identities`**, which may then read, add, replace and delete documents:

```yaml
ingest_identities:
  - arn:aws:iam::222233334444:role/acme-orders-dev-sync
```

- It is a role of this account, with no path, that exists and carries the factory's permissions boundary,
  as every role the factory's items make does. Another item's `service_identity` or `instance_identity`
  is one. Write the ARN out: a value taken from an item made in the same run isn't known in time.
- **To let the app take uploads itself**, name its own role, the output `service_identity`.
- People can't be named, and the factory's readers can't open a document.
- A role gets list, read, add, replace and delete in this bucket. It can't remove old versions.
- Each use has its own policy. Two uses can name the same role, and it keeps the other's rights when one
  use goes. A role takes 10 such policies by default.
- **Take a role out of the list, and run the pipeline, before you remove that role**: AWS doesn't delete a
  role that has a policy of this item.

**Nothing tells the app about a new document.** It lists the bucket from time to time, compares each
object's ETag with what it has indexed, and takes out what is gone. The container keeps running between
requests, so it can index in the background, but a new version stops it: make the work resumable. For a
moment two containers run.

A replaced or deleted document can be brought back for 30 days, and stays in the index until the app takes
it out.

## The index

The app signs in as the database's master user, so it makes the extension and its tables itself. The
database lets in the app's containers only.

```sql
CREATE EXTENSION IF NOT EXISTS vector;

CREATE TABLE IF NOT EXISTS chunks (
  document  text NOT NULL,
  part      integer NOT NULL,
  model     text NOT NULL,          -- EMBEDDING_MODEL
  content   text NOT NULL,
  embedding vector(1024) NOT NULL,
  PRIMARY KEY (document, part, model)
);

CREATE INDEX IF NOT EXISTS chunks_embedding ON chunks USING hnsw (embedding vector_cosine_ops);

-- The five parts nearest to a question, $1 being its embedding.
SELECT document, content FROM chunks WHERE model = $2 ORDER BY embedding <=> $1 LIMIT 5;
```

Send every value as a bound parameter, apart from the SQL, and never write it into the statement: a syntax
error quotes a piece of the statement in the database's log.

`amazon.titan-embed-text-v2:0` gives 1,024 dimensions unless asked for 512 or 256, and takes one text of up
to 8,192 tokens in each request. An index on a `vector` column takes at most 2,000 dimensions.

## Who can call the app

Everything in the network's subnets, and `client_cidrs`. Nothing on the internet. AWS checks no identity
here, so **the app needs its own sign-in**. It reads every document, so it must also check who may see
which.

Without `certificate_arn` and `hostname`, questions and answers cross the company network as plain HTTP.
See [HTTPS](../../modules/container-service/README.md#https).

## Prompts and answers

| Place | What is kept | Who can read it |
|---|---|---|
| this item | nothing. Bedrock's own log of calls (model invocation logging) is off unless someone switches it on for the account | |
| the documents bucket | the documents, and replaced or deleted ones for 30 days | the app, each of `ingest_identities`, the pipeline's role |
| the database | the index, which holds text of the documents, and whatever else the app writes. 7 days of backups | the app, and the pipeline's role, which can read the password and run code as the app |
| the app's logs | whatever the app writes, for 30 days | **everyone with the factory's read access**, the pipeline's role |
| the database's log | the first line of an error, which can quote a bad value. Not the failed statement, nor the details | the same. [More](../../modules/postgres/README.md#the-databases-log) |
| Bedrock | depends on the model and on the account's data retention setting. **Some models keep prompts and answers for up to 30 days or share them with the model's maker** | AWS, and that maker |

The factory's `reader` reads logs but never the data inside a resource: it can open no document and not read
the database's password. So never log prompts, answers or document text.

**Whoever controls the app's pipeline can reach the documents and the database**, since they decide what the
pipeline's role runs. So protect the app's repository as you would the documents. The platform team, as
`FactoryAdmin`, can reach everything in the account.

For private documents, ask the platform team to set the account's data retention to `none`
(`aws bedrock put-account-data-retention --mode none`). Bedrock then refuses the models that insist on
keeping prompts. This item can't set it: it holds for the whole account, and the provider has no resource
for it. If invocation logging is switched on, prompts land in that log too.

A document can hold text that is meant to steer the model. Do not let an answer decide what the app does.

## Before you use it

- **Choose the models** and have them enabled, as above.
- **The network team** provides private subnets in two zones, or the plan stops, with a way through NAT or
  VPC endpoints to every service below. The subnets are the company's, so only that team can make endpoints
  there.

  | Endpoint | For |
  |---|---|
  | `bedrock-runtime` | the models. It is enough for a regional profile too |
  | `secretsmanager` | the database's password |
  | `s3`, the gateway kind | documents, and image layers in ECR |
  | `ecr.api`, `ecr.dkr`, `logs` | starting the container |

  Private DNS is on, and the endpoints' security groups let port 443 in from the subnets. Without NAT the
  image must be in ECR.
- **The app** answers `health_path` with a status from 200 to 299, without sign-in, within about 2 minutes
  of the start. That path must not call a model or the database.
- **The image** is public or in ECR, with its own tag or digest for each release.

## Changing it later

**Never change `name`.** The run deletes the app and then stops at the old database. The documents are safe,
but the app is down until the old `name` is back.

| Change | What happens |
|---|---|
| `model`, `image`, `variables`, `health_path` | a new container starts beside the old one, which stops once the new one is healthy |
| `embedding_model` | the same, but vectors of two models can't be compared: the app must embed every document again, with another column if the number of dimensions differs |
| `port` | a new container. The app is unreachable until it is healthy |
| `size` | a new container. The database restarts in its next maintenance window, for minutes |
| `ingest_identities`, `client_cidrs` | nothing restarts |
| `certificate_arn` and `hostname` | `url` changes, with a short break, as in [`api-postgres`](../../solutions/api-postgres/README.md#changing-it-later) |

A change of the company's `allowed_regions` changes the app's rights at the next run.

## Removing it

Ask the platform team **first**. Keep this order:

1. **Team:** copy out the documents you need, and stop what adds more.
2. **Platform**, as `FactoryAdmin`: switch off the database's protection, as in
   [step 1 of `postgres`](../../modules/postgres/README.md#removing-it), and empty the bucket, old versions
   included, with "Empty" in the S3 console. This can't be undone.
3. **Team:** take the item out of the app spec and run the pipeline. It deletes the app, then the database
   with a last snapshot, then the bucket. No run may come between 2 and 3.

**Without step 2** the run deletes the app, takes their rights from `ingest_identities` and stops at the
database. The database and the documents are safe, and the bucket keeps its settings, since it comes after
the database. Putting the item back brings the app back, with another name for its load balancer.

**If only the bucket was not emptied**, the run stops there last. The documents remain, but the bucket has
lost its versioning, lifecycle rules, public access block and HTTPS rule by then. The account's own block on
public storage still holds. Empty it and run again.

## Not proven live

The tests use a simulated provider, and no call to Bedrock was made. Each module's README lists its own.
From search excerpts of AWS's documentation:

- the condition `bedrock:InferenceProfileArn`, the regions a policy must name for a profile, and that a
  guardrail that stops one region of a profile makes calls fail
- that RDS lets `log_min_error_statement` and `log_error_verbosity` be set, and what the database's log then
  holds
- that global profiles carry the region `unspecified`, which no list of regions holds
- who must enable a model and how, and which sellers are in AWS Marketplace
- the data retention setting, its command and which models keep prompts. What a new account starts with is
  told differently by different sources: read it with `aws bedrock get-account-data-retention`
- the numbers of the default embedding model and of `pgvector`

From memory only:

- that the master user may create the extension on PostgreSQL 17
- the 60 seconds of the load balancer, that the factory's `reader` can download the database's log, and the
  limit of 10 policies on a role
- what the pipeline's role can reach, as the table of prompts and answers has it
- that only the owner of shared subnets can make endpoints there
- that `s3:ListBucket` and `s3:GetObject` are enough for every way an SDK reads a document
- that read access covers the three `aws bedrock` commands above
- which error each refusal gives
- that Terraform takes a bucket's settings off before S3 refuses to delete it
