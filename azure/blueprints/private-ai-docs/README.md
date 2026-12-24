# azure/private-ai-docs

An app of yours that answers questions about your own documents. The app runs on Azure Container Apps, models on
Azure OpenAI, the search index on Azure AI Search, and the documents in a storage account. All of it is reached on
the company network only.

**You bring the app.** Reading the files, cutting them up, embedding, indexing, searching and prompting are the work
of your image, and so is making [the search index](#the-search-index). Nothing is indexed by itself.

| Setting | Meaning | Default |
|---|---|---|
| `image` | your app's container image, for `linux/amd64` | required |
| `model`, `model_version` | azure only: the Azure OpenAI model that answers, and its version, as Azure lists them | required |
| `embedding_model` | azure only: the model that makes embeddings, used in its version `1` | `text-embedding-3-large` |
| `app_subnet` | azure only: name of a subnet delegated to `Microsoft.App/environments`. **Each use needs one to itself** | required |
| `ingest_identities` | azure only: object IDs of the managed identities or service principals that load documents | `[]`: none |
| `registry` | azure only: resource ID of the Azure container registry `image` is in, if it is private | none |
| `name` | keeps two uses in one boundary apart. Never change it | `docs` |
| `port`, `health_path` | where your app listens, and the path that answers when it is healthy | `8080`, `/health` |
| `variables` | your app's environment variables. Never a secret | `{}` |
| `size` | `small`, `medium` or `large`. [What it sets](#size-and-quota) | `small` |
| `subnet` | azure only: name of the subnet for the private endpoints. Not `app_subnet` | the network's first one |
| `private_dns_zones` | azure only: map of zone name to resource ID, for `privatelink.openai.azure.com`, `privatelink.search.windows.net` and `privatelink.blob.core.windows.net`. Empty if your company registers private endpoints itself | `{}` |

| Output | Meaning |
|---|---|
| `url` | the app's address |
| `documents_storage` | address of the documents container |
| `service_identity` | object ID of the managed identity the app runs as |

Built from [`container-service`](../../modules/container-service/README.md),
[`object-store`](../../modules/object-store/README.md),
[`private-endpoint`](../../modules/private-endpoint/README.md),
[`workload-identity`](../../modules/workload-identity/README.md) and
[`names`](../../modules/names/README.md). Their READMEs have the details.

## What the app gets

`variables` may hold none of these, nor the names every blueprint of this kind keeps for itself
(the `DATABASE_` names, though no database is made here).

| Variable | Value |
|---|---|
| `AZURE_OPENAI_ENDPOINT` | the Azure OpenAI account's address |
| `MODEL`, `EMBEDDING_MODEL` | names of the two deployments, which are the names of the models |
| `SEARCH_ENDPOINT` | the search service's address |
| `DOCUMENTS_STORAGE` | address of the container `documents` |
| `AZURE_CLIENT_ID` | the app identity's client ID. Azure's client libraries read it |

Sign in with Entra ID tokens: there is no key. The token's scope is `https://cognitiveservices.azure.com/.default`
for Azure OpenAI, `https://search.azure.com/.default` for search and `https://storage.azure.com/.default` for the
documents. Azure's libraries ask for them by themselves (from memory).

## Who may do what

| Who | May | On |
|---|---|---|
| the app | `Cognitive Services OpenAI User`: call the models | this Azure OpenAI account |
| | `Search Index Data Contributor`: query, add, change and remove what is in an index | this search service |
| | `factory-search-index-<boundary id>`: read, make, change and delete indexes | this search service |
| | `Storage Blob Data Reader`: list and read documents | the container `documents` |
| each of `ingest_identities` | `Storage Blob Data Contributor`: read, add, replace and delete documents | the container `documents` |
| the deploy identity | everything with documents, by its role on the whole subscription | |
| the factory's readers and auditors | nothing with documents: they see settings, not content | |

- With `registry`, the app also has `AcrPull` on it.
- **Whoever controls the team's pipeline reaches the documents and the index.** The deploy identity has the data
  role on the subscription, may grant these search roles to any app, and may switch public access back on where no
  policy stops it.
- `ingest_identities` are services only: the deploy identity may give a person or a group no such role
  ([`boundary`](../../solutions/boundary/README.md)), and Azure is told that each is a service principal (not
  proven live). The account has no public access, so **they load documents from the company
  network**. An identity must exist before it is named: another item's `service_identity` is such an ID, written out
  after that item's run. The deploy identity can't be named: the plan refuses it.
- To let the app take uploads itself, name its own `service_identity`. It can then change and delete every file.
- **Check your callers.** Anyone on the company network can call the app without signing in, and the app can read
  every document.

## The search index

The index is data of the search service, not a resource Terraform can make, and the service has no public access.
So the app makes it, from the company network:

- **Create the index if it is missing**: on the first start, and after the item was removed and put back.
- After a change of `embedding_model`, whose vectors may have another length, make a new index, embed every
  document again, then delete the old one.
- An index that holds text of removed files can also be deleted and made again.

`Search Index Data Contributor` only works with what is in an index. The second role comes from
[`boundary`](../../solutions/boundary/README.md), which must have run with it before this item. It has the actions
`Microsoft.Search/searchServices/indexes/read`, `write` and `delete`, and nothing on the service itself. The
built-in `Search Service Contributor` could also switch public access and keys back on, so it is not used.

## Documents

The container starts empty. Load files with an identity in `ingest_identities`, for example with `azcopy` or an
Azure storage library.

- **A new, changed or removed file shows in answers only after your app has indexed it.** A removed file's text
  stays in the index, and in answers, until your app removes it from there.
- A replaced or deleted file can be restored for 30 days.
- The index is made from the documents, so only the documents are protected.

## Models

- The deployments are `Standard`: prompts are processed in the boundary's region. `GlobalStandard` and
  `DataZoneStandard` can process them elsewhere, and are not offered.
- **`model` or `embedding_model` that the region does not offer as `Standard` fails the run**, and so does a
  version it does not offer. Newer models are often offered only as global or data zone deployments. Look first:
  `az cognitiveservices model list --location <region>` (from memory, not run).
- Versions never upgrade by themselves. Azure retires model versions; after that, calls fail. Change the setting
  in time. Whether a retired deployment also blocks a run is not known.
- `embedding_model` must have a version `1`.
- **A new `model` or `embedding_model` is deployed first, then the app gets its name, then the old one goes.** If
  the new one fails, the old one goes on serving. Both need quota for a moment. The old deployment is removed as
  soon as the app's update is done, so calls of the old revision may fail until the new one serves.
- A new `model_version` changes the deployment in place.
- After a new `embedding_model`, the app needs a new index and has to embed every document again.

## Size and quota

| `size` | app | each deployment's capacity (thousands of tokens a minute) | search service |
|---|---|---|---|
| `small` | 0.5 vCPU, 1 GiB | 10 | `basic`, 1 replica |
| `medium` | 1 vCPU, 2 GiB | 50 | `standard`, 1 replica |
| `large` | 2 vCPU, 4 GiB | 100 | `standard`, 2 replicas |

- Quota is per subscription, region and model. Without it the run fails with `InsufficientQuota`: take a smaller
  size, or have the platform team ask Azure for more. What one unit is differs by model (from memory).
- On error 429 the app waits and tries again. Tokens are billed and nothing here caps them: ask for a budget alert.
- A search service costs money while it exists, used or not. With one replica Azure promises no availability, and
  `large` has two, which covers queries only (from memory).
- A change of size changes the service's tier in place, by the provider's plan. Azure may refuse it for lack of
  capacity in the region, or if a smaller tier cannot hold the index (from a web search, not tried).

## Logs and data

- **Never log prompts, answers or document text**: whoever reads the logs reads them.
- The item sets no diagnostic logs; the deploy identity cannot. The app's output is kept only once the platform
  team adds a setting to its environment. Azure's activity log records changes to the resources.
- **Azure OpenAI may store prompts and answers to watch for abuse**, and Microsoft staff may look at flagged ones,
  unless Microsoft exempts the company (from a web search; Microsoft's own page was not reachable). The period,
  30 days by that search, is not confirmed: ask Microsoft.
- Some ways of calling the models also keep what was sent, such as the Responses API unless `store` is false (from
  memory).
- The provider puts the search service's admin keys in the Terraform state. They do not work while key sign-in is
  off.

## Before you use it

- Register `Microsoft.App`, `Microsoft.ContainerService`, `Microsoft.CognitiveServices`, `Microsoft.Search`,
  `Microsoft.Storage`, `Microsoft.ManagedIdentity` and `Microsoft.Network`, as [here](../../README.md).
- The network team provides `app_subnet`, at least `/27`, and another subnet for the private endpoints.
- The three private endpoints' names have to get into DNS, through `private_dns_zones` or your company's
  automation. A network with DNS servers of its own has to forward to Azure's resolver.
- **The boundary may need an exception for `public_ip`**, as for every
  [Container Apps environment](../../modules/container-service/README.md). Not tried live.
- A private image, also from a registry in another subscription, works as in
  [`api-postgres`](../../solutions/api-postgres/README.md#a-private-image). The public image released first there
  runs as this app, with its rights on the models, the search service and the documents: use only an image you
  trust, and load no documents until your own image runs.
- A failed first run, and whether a new version serves: as in
  [`api-postgres`](../../solutions/api-postgres/README.md#when-a-deployment-fails). The app has four minutes to
  answer `health_path`, which must not call a model or the index. A new role takes some minutes to work.

## Changing it later

| Setting | What a change does |
|---|---|
| `name` | **never change it: the plan is refused**, as it would replace the documents' account. Two uses whose names differ only in hyphens get the same storage account name: the second fails as "name taken" (from the names, not run) |
| the boundary's region | **the plan is refused**, for the same reason. The guard exists once a run has made the container `documents` |
| `image`, `port`, `health_path`, `variables`, `registry` | a new revision of the app |
| `model`, `embedding_model`, `model_version` | see [Models](#models) |
| `size` | a new revision of the app, the deployments' capacity and the search service, in place |
| `ingest_identities` | grants and removes the role |
| `app_subnet` | **replaces the app and its environment**; `url` changes |
| `subnet`, `private_dns_zones` | replaces private endpoints, or their DNS entries; calls fail until DNS follows |

## Removing it

**This needs the platform team. Ask it first.** The run deletes the app, the deployments, the Azure OpenAI account,
the search service with its index and the roles, then fails at the container `documents`: the account's policies
refuse to delete it. The documents, their account and its private endpoint, and the app's identity are kept.

- **After a mistake:** put the item back, with the same `name`, and run. The same identity gets its roles again,
  and the app indexes the documents into a new index.
- **On purpose:** the platform team copies the documents if they are wanted, exempts that one storage account from
  the two keep policies, and the pipeline runs again. Or it deletes the account itself and then the pipeline runs.

The Azure OpenAI account is purged when Terraform removes it, so its name is free at once. One deleted by hand stays
reserved for 48 hours unless somebody purges it (from a web search).

## Not proven live

The tests use a simulated provider. The real provider, against a stand-in for Azure, applied this, found nothing to
change, deployed a new model before removing the old one, stopped a removal at the container and put it back.
The stand-in accepts whatever it is sent. Known from documentation, a web search or memory only:

- that the app's roles are enough to embed, to answer and to search
- that the three actions of the index role are enough to make an index with Entra sign-in on the private address
- which models and versions a region offers as `Standard`, quota, and the change of a search service's tier
- that Azure takes these settings with key sign-in and public access off, and the three private endpoints
- that Terraform needs no access to the documents' data address
- how soon a new role works, and everything said above about what Azure stores
