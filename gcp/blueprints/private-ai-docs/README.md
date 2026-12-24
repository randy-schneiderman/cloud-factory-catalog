# gcp/private-ai-docs

An app that answers questions about your own documents. The app runs on Cloud Run and calls Vertex AI
models. The documents are in a private bucket, and the search index is in PostgreSQL with `pgvector`.
The app and the database are on the company network only.

**You bring the app.** The item gives you the parts. Reading the documents, embedding and searching
them and prompting the model are the work of your image.

| Setting | Meaning | Default |
|---|---|---|
| `image` | your app's container image | required |
| `model` | gcp only: ID of the model that answers | required |
| `embedding_model` | gcp only: ID of the model that makes the index | `gemini-embedding-001` |
| `ingest_identities` | gcp only: which services may read, add, replace and delete documents | `[]`: nobody but the deploy identity |
| `callers` | gcp only: who may call the app | `[]`: nobody but the deploy identity |
| `name` | keeps two uses in one boundary apart | `docs` |
| `port` | the port your app listens on | 8080 |
| `health_path` | answers when your app is healthy | `/health` |
| `variables` | environment variables. Never a secret | `{}` |
| `size` | `small`, `medium` or `large`, for the app and the database | `small` |
| `subnet` | gcp only: name of the subnet to use | the first in the boundary's region |

| Output | Meaning |
|---|---|
| `url` | the app's address |
| `documents_storage` | name of the documents bucket |
| `service_identity` | email of the service account the app runs as |

Built from [`container-service`](../../modules/container-service/README.md),
[`object-store`](../../modules/object-store/README.md),
[`postgres`](../../modules/postgres/README.md) and
[`workload-identity`](../../modules/workload-identity/README.md). Their READMEs have the details. The
database keeps 7 days of backups and has no standby, since the index can be made again from the
documents.

## What the app gets

`variables` may not hold any of these, nor `PORT`, `K_SERVICE`, `K_REVISION` and `K_CONFIGURATION`,
which Cloud Run sets.

| Variable | Value |
|---|---|
| `MODEL`, `EMBEDDING_MODEL` | the two settings |
| `GOOGLE_CLOUD_PROJECT` | the project |
| `GOOGLE_CLOUD_LOCATION` | the boundary's region |
| `DOCUMENTS_STORAGE` | name of the documents bucket |
| `DATABASE_HOST`, `DATABASE_NAME`, `DATABASE_USER`, `DATABASE_AUTH` | the database, as in [`postgres`](../../modules/postgres/README.md#how-an-app-connects) |
| `SEARCH_ENDPOINT` | the same address as `DATABASE_HOST` |

Its service account has these rights and no others:

| Right | Where |
|---|---|
| `factoryModelUser`: call models | the project |
| `roles/storage.objectViewer`: read documents | this bucket |
| `roles/cloudsql.instanceUser`: sign in | the project, but it is a user of this database only |

## Calling models

Make a Vertex AI client with the project and location above, and take the model names from the
variables. Then a retired model is a change of a setting, not of the code.

| The role allows | It does not allow |
|---|---|
| generating an answer, whole or streamed | tuning or training |
| embeddings | batch jobs |
| | context caches that the app makes, and stored sessions |
| | uploaded files, RAG Engine, agents |
| | listing models, or reading what there is |

`factoryModelUser` holds `aiplatform.endpoints.predict` alone, and
[`boundary`](../../solutions/boundary/README.md#calling-models) says why. Counting tokens probably
needs the same permission. A team that needs more asks the platform team.

**What it may call.** The app cannot list models. It finds out by a small call to each when it starts,
outside `health_path`:

| Answer | Meaning |
|---|---|
| 404 | the region does not serve the model, or it is retired. Choose another |
| 403 | the grant is minutes old, so try again; or the company's organization policy `vertexai.allowedModels` refuses the model; or a partner's model has not been turned on in Model Garden, which the platform team does |
| 429 | Google's shared capacity is busy. Wait longer each time and try again |

Google's page "Model versions and lifecycle" has the retirement dates.

### Where a model runs

| Endpoint | Where prompts are processed | Use it? |
|---|---|---|
| the boundary's region | in that region, for the models that Google's page "Data residency" lists | yes: `GOOGLE_CLOUD_LOCATION` |
| `us` or `eu` | anywhere in the United States or the European Union | no: `allowed_regions` holds single regions |
| `global` | anywhere in the world | never |

**Only the app's code holds to this.** `allowed_regions` limits where things are stored, not where a
model runs, and the app's role works at every endpoint. This item gives the app the right location and
refuses another one in `variables`. It cannot stop code that names `global` itself. The company can
try the organization policy `gcp.restrictEndpointUsage`, which refuses calls to the API endpoints it
names. This item does not set it.

Some models are offered only at `global` or in a multi-region. They cannot be used here. If the region
serves no model that will do, talk to the platform team before you build: a boundary in another region
is the way out.

Grounding with Google Search or Maps sends queries out of the region too, and Google keeps them for a
time. Do not use it for private documents.

### Never pass `gs://` to a model

A call can name a file as `gs://...`. By an unofficial report, Google's service agent then reads it,
not the app, so the call may reach buckets that the app has no right to. So the app reads the document
itself and sends its content. Above all, never pass on a path or an address that came from a user or
from a document.

## Prompts and answers

| Place | What is kept | Who can read it |
|---|---|---|
| this item | nothing | |
| the app's logs | whatever the app writes, and the URL of each request | **everyone who may read the project**, for 30 days. The logs are stored in `global` unless the company set another place |
| the documents bucket | the documents, old versions included | the app, each of `ingest_identities`, the deploy identity |
| the database | the index, which holds the text of the documents, and whatever else the app writes | the app, and the deploy identity, which can run code as the app or export the database |
| the database's log | the message of an error, which can quote a bad value or, for a syntax error, a piece of the statement. Neither the whole statement nor the details | **everyone who may read the project** |
| Google's cache in memory | parts of prompts, for up to 24 hours. Newer models may also have one on disk | nobody. The platform team can turn it off for the project |
| Google's watch for abuse | prompts, in some cases, when the company has no invoiced billing account | Google. The company can ask for an exception |

The project's owners can reach all of it too, and so can whoever of the platform team holds a role over
the logs, the documents or the database.

So never log prompts, answers or document text, and never put a question in a URL. **The people the factory gives read access can read the project's logs, but not the data.**

**Whoever controls the app's pipeline can reach the documents and the database**, since they decide what
the deploy identity runs. So protect the app's repository as you would the documents.

Send every value to the database as a bound parameter, apart from the SQL, and never write it into the
statement: a syntax error quotes a piece of the statement in the log. The driver gives the app the whole
error. [Finding errors](../../modules/postgres/README.md#finding-errors) says more.

The model's answers can repeat anything the app gives it. A document can also hold text that is meant
to steer the model, so do not let an answer decide what the app may do.

## Documents

- Reading them always needs sign-in, but the bucket is not limited to the company network.
- The app only reads them, and **the bucket starts empty. A team can load it only through a service that
  it names**, which may then read, add, replace and delete documents:

  ```yaml
  ingest_identities:
    - serviceAccount:sync@acme-orders-dev.iam.gserviceaccount.com
  ```

  It gets `roles/storage.objectUser` on this bucket. Another item's `service_identity` is an email, so
  write `serviceAccount:` before it. The account must exist before it is named, or the apply fails: if
  another item makes it, run the pipeline for that item first. People and groups are refused: no person
  gets write access.
- Name the bucket in the client without looking it up first: the app may read what is in the bucket,
  not the bucket's settings.
- A deleted or replaced document can be brought back for 30 days, and from soft delete for 30 more. It
  also stays in the index until the app takes it out.
- **Every caller reaches every document**, because the app reads them all. If some may see only part of
  them, the app must check who asks.

## The index

The app makes it, since only the app can sign in to the database:

```sql
CREATE EXTENSION IF NOT EXISTS vector;

CREATE TABLE IF NOT EXISTS chunks (
  document  text NOT NULL,
  part      integer NOT NULL,
  model     text NOT NULL,          -- EMBEDDING_MODEL
  content   text NOT NULL,
  embedding vector(1536) NOT NULL,
  PRIMARY KEY (document, part, model)
);

CREATE INDEX IF NOT EXISTS chunks_embedding ON chunks USING hnsw (embedding vector_cosine_ops);

-- The five parts nearest to a question, $1 being its embedding.
SELECT document, content FROM chunks WHERE model = $2 ORDER BY embedding <=> $1 LIMIT 5;
```

- An index on a `vector` column takes at most 2000 dimensions. `gemini-embedding-001` gives 3072 unless
  you ask for fewer, so set its output dimensionality to 1536. Use the same number for documents and
  questions.
- `gemini-embedding-001` takes one text in each request.
- The CPU works only during a request, and a request ends after five minutes. So index in a request, a
  few documents at a time, and not in the background.

## Who can call the app

Callers must be on the company network **and** sign in with a Google identity named in `callers`. Each
request carries an ID token made for `url`. Until `callers` names someone, only the deploy identity
can call it. [`api-postgres`](../../solutions/api-postgres/README.md#who-can-call-it) has an example;
the rules are the same.

## Before you use it

- **Choose the models.** Look up which ones the boundary's region serves by itself, and when each is
  retired.
- **The network team** provides:
  - a subnet in the boundary's region, with free addresses for the app's instances and one for the
    database
  - Private Google Access on that subnet. All of the app's traffic goes through it
  - names that resolve to a private way to Google's APIs: `storage.googleapis.com`,
    `<region>-aiplatform.googleapis.com` and, for callers, the `run.app` name of `url`
- **The boundary** must have the role `factoryModelUser`. Without it the run stops at the grant.
- **The deploy identity** needs some rights for the database's address. See
  [Rights the endpoint needs](../../modules/postgres/README.md#rights-the-endpoint-needs).
- **The cost.** Models are billed by the token, and nothing here caps that. Ask the platform team for a
  budget alert, which warns and stops nothing, and limit the length of answers. For steady capacity
  Google sells Provisioned Throughput.
- **The image** is for `linux/amd64`, in Artifact Registry or public on Docker Hub, with its own tag or
  digest for each release.
- The app answers `health_path` within four minutes of starting. That path must not call a model or the
  database: three failures in a row restart the app.

## Changing it later

- **Never change `name`.** It renames nothing: the pipeline deletes the app and stops at the old
  database. The bucket stays if it holds documents. The app is down until the old `name` is back and
  the pipeline has run again.
- `model` starts a new version of the app and nothing else.
- `embedding_model` does the same, but vectors of two models cannot be compared. Embed every document
  again, and change the column if the number of dimensions differs.
- `size` restarts the database, so it is away for some minutes.
- `subnet` moves the app and gives the database another address: the app is without it until both are
  done.
- `callers`, `ingest_identities`, `variables`, `port`, `health_path` and `image` leave the database
  running.
- The region comes from the boundary.

## Removing it

Ask the platform team first: the database is protected, and so is a bucket that holds anything.

1. Copy out the documents you need, and stop what adds more.
2. Take the item out of the app spec and run the pipeline. It deletes the app and the grants, and
   **fails, as it should,** at the database, and at the bucket unless that is empty. The data is safe.
3. The platform team empties the bucket, old versions included. This cannot be undone after the 30 days
   of soft delete:

   ```sh
   gcloud storage rm --all-versions "gs://<documents_storage>/**"
   ```
4. Follow [Removing a database on purpose](../../modules/postgres/README.md#removing-a-database-on-purpose)
   from its step 2, in that order. Once step 3 has emptied the bucket, the next run, step 4 there, deletes
   it. That run still fails at the database instance, as it should, until the platform team deletes that.

The APIs stay on. To undo step 2, put the item back and run the pipeline: the app comes back, perhaps
with another address for the database.

## Not proven live

The tests use a simulated provider; each module's README lists what is not proven there. From
documentation as search results quote it:

- That `aiplatform.endpoints.predict` is enough to generate, stream and embed.
- That the global endpoint may process anywhere, and which models a region serves.
- What Google caches and keeps of prompts, and for how long.
- That a `vector` index takes 2000 dimensions, and that `gemini-embedding-001` gives 3072 and takes one
  text in each request.
- That `gcp.restrictEndpointUsage` covers the global Vertex AI endpoint, and what
  `vertexai.allowedModels` refuses.

From memory or an unofficial source only:

- **Who reads a `gs://` file named in a call to a model**, and whether it can be one in another bucket,
  the Terraform state included. Try this first.
- That each row under "It does not allow" is refused, and that counting tokens is allowed.
- Which error means what in the table of answers.
- That `roles/viewer` lets people read the app's logs, and that these hold the URL of each request.
- That `<region>-aiplatform.googleapis.com` works through Private Google Access from Cloud Run.
- That the database's log then holds neither statements nor details, and that the project's readers can
  read it.
- What the deploy identity can reach, as the table of prompts and answers has it.
- That the app may create the extension and tables with the database role it has.
- The five minutes for a request.
- A grant takes a while to work everywhere, so the app's first calls can be refused for some minutes.
