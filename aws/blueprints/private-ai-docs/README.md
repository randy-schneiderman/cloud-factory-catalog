# aws/private-ai-docs

An app that answers questions about your own documents. The app runs on ECS Fargate behind an internal load
balancer. An Amazon Bedrock knowledge base cuts the documents of a private S3 bucket into pieces, turns each
into a vector and keeps them in S3 Vectors. The app searches them and prompts a model.

**You bring the app.** Taking the question, searching the knowledge base and prompting the model are the work
of your image. Indexing the documents is done for you.

| Setting | Meaning | Default |
|---|---|---|
| `image` | your app's container image, for x86-64 | required |
| `model` | aws only: the Bedrock model that answers. See [Choosing a model](#choosing-a-model) | required |
| `embedding_model` | aws only: the Bedrock model that makes the index. See [The index](#the-index) | `amazon.titan-embed-text-v2:0` |
| `ingest_identities` | aws only: ARNs of the IAM roles that may read, add, replace and delete documents | `[]`: none |
| `name` | keeps two uses in one boundary apart. [Never change it](#changing-it-later) | `docs` |
| `port`, `health_path` | where your app listens, and the path that answers when it is healthy | `8080`, `/health` |
| `variables` | your app's environment variables. Never a secret | `{}` |
| `size` | `small`, `medium` or `large`, for the app | `small` |
| `certificate_arn`, `hostname` | aws only: for HTTPS, both or neither | none: HTTP |
| `client_cidrs` | aws only: private IPv4 ranges that may call, beside the network's own subnets | `[]` |

| Output | Meaning |
|---|---|
| `url` | the app's address |
| `documents_storage` | name of the documents bucket |
| `service_identity` | ARN of the role the app runs as |

Built from [`container-service`](../../modules/container-service/README.md),
[`object-store`](../../modules/object-store/README.md) and `names`. Their READMEs have the details. Its own
resources are the vector bucket and index, the knowledge base with its data source, an hourly schedule and
their two roles.

## What the app gets

`variables` may hold none of these, nor the names every blueprint of this kind keeps for itself
(`DATABASE_HOST` and the other `DATABASE_` names), though no database is made here.

| Variable | Value |
|---|---|
| `SEARCH_ENDPOINT` | the knowledge base's ID, not an address |
| `MODEL` | the `model` setting |
| `DOCUMENTS_STORAGE` | name of the documents bucket |
| `AWS_REGION`, `AWS_DEFAULT_REGION` | the boundary's region |

## Who may do what

| Role | May | On |
|---|---|---|
| the app's | `bedrock:Retrieve` | this knowledge base |
| | `bedrock:InvokeModel`, `InvokeModelWithResponseStream` | `model`, or the profile and, only through it, its model in the allowed regions |
| `<name>_kb`, the knowledge base's | `bedrock:InvokeModel` | `embedding_model` |
| | list and read | the documents bucket |
| | put, read, query and delete vectors, read the index | this index |
| `<name>_sync`, the schedule's | `bedrock:StartIngestionJob` | this knowledge base |

All carry the factory's permissions boundary. Only this account's knowledge bases can take the `_kb` role, and
only its schedules the `_sync` role.

**The app can't open a file in the bucket.** It answers from the pieces that the search returns. So it can't
hand a user the file itself, and takes no uploads unless you name its role in `ingest_identities`.

## Choosing a model

This is about `model`, which answers. Models are retired, so take its name from `MODEL`: a new model is then
a change of a setting. AWS announces most ends about 6 months ahead, some only 45 days; the model's page in the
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

The app makes two calls, with an AWS SDK and no keys:

1. `Retrieve` of `bedrock-agent-runtime`, with `SEARCH_ENDPOINT` as `knowledgeBaseId`. It returns the pieces
   of documents nearest to the question, each with its file's `s3://` address.
2. `Converse` or `InvokeModel` of `bedrock-runtime` with `MODEL`, whole or streamed, the pieces in the prompt.

Refused: `RetrieveAndGenerate`, the `bedrock-mantle` endpoint, agents, Bedrock Guardrails, batch jobs, tuning
and listing models.

- On `ThrottlingException` (429) wait longer each time and try again. A new account's quotas can be low;
  the platform team asks AWS for more.
- Tokens are billed and nothing here caps the cost. Limit the length of answers, and ask the platform team
  for a budget alert, which warns and stops nothing.
- The load balancer closes a request in which nothing is sent for 60 seconds. Stream long answers.

## Documents

**The bucket starts empty, and a team can load it only through a role that it names
in `ingest_identities`**, which may then read, add, replace and delete documents:

```yaml
ingest_identities:
  - arn:aws:iam::222233334444:role/acme-orders-dev-sync
```

- It is a role of this account, with no path, that exists and carries the factory's permissions boundary,
  as every role the factory's items make does. Another item's `service_identity` or `instance_identity`
  is one. Write the ARN out: a value taken from an item made in the same run isn't known in time.
- **To let the app take uploads itself**, name its own role, the output `service_identity`. It can then also
  open, change and delete every file.
- People can't be named, and the factory's readers can't open a document.
- A role gets list, read, add, replace and delete in this bucket. It can't remove old versions.
- Each use has its own policy. Two uses can name the same role, and it keeps the other's rights when one
  use goes. A role takes 10 such policies by default.
- **Take a role out of the list, and run the pipeline, before you remove that role**: AWS doesn't delete a
  role that has a policy of this item.

A replaced or deleted document can be brought back for 30 days.

### When a document becomes searchable

Nothing in S3 tells Bedrock. **A schedule starts a sync every hour**, which takes what is new, changed or
removed since the last one.

- A new or changed document is found within about an hour, plus the time to index it. The first sync of many
  documents takes much longer.
- A start that fails, for example because another use started a sync in the same 10 seconds (AWS takes one a
  region) or one is still going, should be tried again, up to 5 times in 30
  minutes (not proven live). Then the next hour's takes over.
- **A removed document is still found until a sync has succeeded**, with its text.
- Nobody is told that a sync failed, and this version has no alarm. Anyone with the factory's read access can look:

  ```sh
  aws bedrock-agent list-ingestion-jobs --region <region> --knowledge-base-id <SEARCH_ENDPOINT> \
    --data-source-id <id>    # from: aws bedrock-agent list-data-sources --knowledge-base-id <SEARCH_ENDPOINT>
  ```

  `get-ingestion-job` then names the files that failed, and why.

### What it reads

Text in `.txt`, `.md`, `.html`, `.doc`, `.docx`, `.csv`, `.xls`, `.xlsx` and `.pdf`, at most 50 MB a file.
Other files are skipped. Pictures and scanned pages are not read. The pieces are cut as Bedrock does by
default, about 300 tokens each. A file `<document>.metadata.json` beside a document gives it attributes that
`Retrieve` can filter by, at most 1 KB of them.

## The index

It is an S3 Vectors index of 1,024 dimensions, cosine distance, private and encrypted. **The documents are the
source and the index is made from them again**, so it has no backup and no protection from deletion.

**The search is by meaning only (semantic).** Bedrock offers no `HYBRID` search, which also matches words, on
S3 Vectors: don't set `overrideSearchType` to it. A part number or a name alone may not find its document.

`embedding_model` must be a model that gives 1,024 dimensions and that the boundary's region serves itself:
`amazon.titan-embed-text-v2:0`, or for example `cohere.embed-multilingual-v3`, which the platform team must
[enable first](#model-access-in-a-new-account). The plan refuses `amazon.titan-embed-text-v1` and
`cohere.embed-v4:0`, which give 1,536. It can't tell the size of another model: with a wrong one the knowledge
base or its sync fails, and **the app has no search until the setting is put back and a sync is done**.

The boundary's region must have S3 Vectors, Bedrock knowledge bases and the model. AWS announced S3 Vectors in
31 commercial regions on 31 March 2026 and in the two GovCloud regions in July 2026, and one more in the
European Sovereign Cloud (search excerpts, checked 24 December 2026). That is not every region: check AWS's
lists for yours before you build.

## Who can call the app

Everything in the network's subnets, and `client_cidrs`. Nothing on the internet. AWS checks no identity
here, so **the app needs its own sign-in**. A search finds pieces of any document, so it must also check who
may see which, for example by a metadata filter on every `Retrieve`.

Without `certificate_arn` and `hostname`, questions and answers cross the company network as plain HTTP.
See [HTTPS](../../modules/container-service/README.md#https).

## Prompts and answers

| Place | What is kept | Who can read it |
|---|---|---|
| this item | no questions and no answers. Bedrock's own log of calls (model invocation logging) is off unless someone switches it on for the account | |
| the documents bucket | the documents, and replaced or deleted ones for 30 days | each of `ingest_identities`, the knowledge base's role, the pipeline's role |
| the vector index | the text of every document, in pieces | the app through `Retrieve`, the knowledge base's role, the pipeline's role |
| the app's logs | whatever the app writes, for 30 days | **everyone with the factory's read access**, the pipeline's role |
| sync jobs | names of files that failed | everyone with the factory's read access |
| Bedrock | depends on the model and on the account's data retention setting. **Some models keep prompts and answers for up to 30 days or share them with the model's maker** | AWS, and that maker |

The factory's `reader` reads logs but never the data inside a resource: it can't open a document, search the
knowledge base or read vectors. So never log questions, answers or document text.

**Whoever controls the app's pipeline can reach the documents and the index**, since they decide what the
pipeline's role runs. So protect the app's repository as you would the documents. The platform team, as
`FactoryAdmin`, can reach everything in the account.

For private documents, ask the platform team to set the account's data retention to `none`
(`aws bedrock put-account-data-retention --mode none`). Bedrock then refuses the models that insist on
keeping prompts. This item can't set it: it holds for the whole account, and the provider has no resource
for it. If invocation logging is switched on, prompts land in that log too.

A document can hold text that is meant to steer the model. Do not let an answer decide what the app does.

## Before you use it

- **Choose the models** and have them enabled, as above. Check that the region has what
  [the index](#the-index) needs.
- **The network team** provides private subnets in two zones, or the plan stops, with a way through NAT or
  VPC endpoints to every service below. The subnets are the company's, so only that team can make endpoints
  there.

  | Endpoint | For |
  |---|---|
  | `bedrock-agent-runtime` | the search |
  | `bedrock-runtime` | the model. It is enough for a regional profile too |
  | `s3`, the gateway kind | image layers in ECR |
  | `ecr.api`, `ecr.dkr`, `logs` | starting the container |

  Private DNS is on, and the endpoints' security groups let port 443 in from the subnets. Without NAT the
  image must be in ECR. Indexing runs inside AWS and needs no way from the company's network.
- **The app** answers `health_path` with a status from 200 to 299, without sign-in, within about 2 minutes
  of the start. That path must not call Bedrock.
- **The image** is public or in ECR, with its own tag or digest for each release.

## Changing it later

**Never change `name`.** It renames nothing: the run would make the app and the index anew, and fails at the
old bucket, which holds documents. The app can be down until the old `name` is back.

| Change | What happens |
|---|---|
| `model`, `image`, `variables`, `health_path` | a new container starts beside the old one, which stops once the new one is healthy |
| `embedding_model` | the knowledge base and the index are replaced, empty. `SEARCH_ENDPOINT` changes, so a new container starts. Until it runs, searches fail; then they find nothing until the next sync, within an hour, has read every document again. All are embedded and billed again |
| `port` | a new container. The app is unreachable until it is healthy |
| `size` | a new container |
| `ingest_identities`, `client_cidrs` | nothing restarts |
| `certificate_arn` and `hostname` | `url` changes, with a short break, as in [`api-postgres`](../../solutions/api-postgres/README.md#changing-it-later) |

A change of the company's `allowed_regions` changes the app's rights at the next run.

## Removing it

Only the documents are worth keeping: everything else is made again from the settings and the bucket.

1. **Team:** copy out the documents you need, and stop what adds more.
2. **Platform**, as `FactoryAdmin`: empty the bucket, old versions included, with "Empty" in the S3 console.
   This can't be undone.
3. **Team:** take the item out of the app spec and run the pipeline. It deletes the app and the schedule, then
   the data source, the knowledge base, the index and the vector bucket, and last the documents bucket.

The data source keeps its vectors when it is deleted; they go with the index a moment later.

The schedule starts a sync every hour, and AWS may refuse to delete a data source or knowledge base while one
runs (a conflict). Run the pipeline again after the sync has finished.

**Without step 2, or by mistake:** the run deletes the app and the index, takes their rights from
`ingest_identities` and stops at the documents bucket. The documents remain, but the bucket has lost its
versioning, lifecycle rules and HTTPS rule by then. Its public access block stays on. Put the item back and
run the pipeline: the bucket gets its settings again, and the app and an empty index are made, which the next
sync fills. The load balancer gets another name.

If a run fails halfway and leaves the vector bucket, its vectors stay, and are billed, until a later run or the
platform team deletes it.

## Not proven live

The tests use a simulated provider, and no call to AWS was made. Each module's README lists its own.

**Check this first in a real account:** the `_sync` role trusts Scheduler only for the `default` schedule group
(`aws:SourceArn`). AWS's guide asks for the group's ARN, by search excerpts, but one forum report says such a
trust was refused. If it is, the run fails at the schedule, or no sync ever starts.

Creating, a second plan with no change, a change of `embedding_model` and removing were tried with the real
provider against a stand-in for AWS, without the app and the documents bucket. It showed that the provider
would move the data source to a new knowledge base in place, so this item replaces it instead.

From search excerpts of AWS's documentation:

- the condition `bedrock:InferenceProfileArn`, the regions a policy must name for a profile, and that a
  guardrail that stops one region of a profile makes calls fail
- that global profiles carry the region `unspecified`, which no list of regions holds
- who must enable a model and how, and which sellers are in AWS Marketplace
- the data retention setting, its command and which models keep prompts
- that a sync takes only what changed, the 50 MB a file, and the 1 KB of attributes
- that the two Bedrock keys must not be filterable metadata
- the five S3 Vectors actions of the knowledge base's role, and the form of its trust
- that a knowledge base whose data source is being deleted gets stuck without its role's rights
- that the schedule can call `StartIngestionJob` this way
- the sizes of the embedding models
- that Scheduler's trust names the schedule group
- that AWS takes one `StartIngestionJob` per 10 seconds and region, that S3 Vectors has no `HYBRID` search, and
  the regions with S3 Vectors

From memory only:

- the list of file types, the default chunk size and that pictures are not read
- that a `rate` schedule starts at once
- which errors of a start Scheduler tries again, and that a removal during a sync can conflict
- that a knowledge base takes no inference profile for its embedding model
- that 30 seconds are enough for a new role, and that deleting an index with vectors in it works
- that the factory's `reader` is refused a search, and can list the sync jobs
- the 60 seconds of the load balancer, and the limit of 10 policies on a role
- what the pipeline's role can reach, as the table of prompts and answers has it
- that only the owner of shared subnets can make endpoints there
- which error each refusal gives
- that Terraform takes a bucket's settings off before S3 refuses to delete it
