# Azure

The items for Azure. Each has a README of its own.

Some steps are done by hand, by the platform team, signed in as the factory's applying identity or as
`Owner` of the boundary's subscription. **The commands below are untested.**

## Before `boundary`: register the resource providers

A new subscription has few services switched on, and nothing here switches them on. Do it once for each
new or supplied subscription, after `account` and before `boundary`. A second run does no harm.

```sh
for namespace in \
  Microsoft.Storage Microsoft.ManagedIdentity \
  Microsoft.Network Microsoft.Compute Microsoft.Insights Microsoft.OperationalInsights \
  Microsoft.App Microsoft.ContainerRegistry Microsoft.ContainerService Microsoft.DBforPostgreSQL \
  Microsoft.RecoveryServices Microsoft.Synapse Microsoft.Sql \
  Microsoft.CognitiveServices Microsoft.Search
do
  az provider register --subscription <cloud_id> --namespace "$namespace" --wait
done
```

`boundary` needs the first two. The others are for the items teams use. The deploy identity may register
more by itself, but the azurerm provider does not do so unless its settings say so.

## Change what is under the lock

`boundary` puts the read-only lock `factory` on the group `factory-<boundary.id>`. **Nobody has to lift it by
hand.** When something there changes, such as `deploy_subject` with a new release of the deploy workflow, the
`boundary` run takes the deploy identity's role away, lifts the lock, makes the change and puts both back.
[How](solutions/boundary/README.md#changing-it).

Until the run is done, some fifteen minutes, the team's deploys fail.

**Only apply a new `deploy_subject` after the last `boundary` apply succeeded.** And before each apply, the
job looks for a `factory-deploy-<boundary.id>` role assignment that is not in the state, deletes it and
waits ten minutes. Without both, a role that a stopped run left behind stays on while the next change
lifts the lock. So:

1. **Pause the team's pipeline**, and let running deploys end.
2. Apply the `boundary` root. The job needs a time limit of 30 minutes or more. If it fails, apply again:
   it goes on where it stopped, and until then the team cannot deploy. If it fails with "already exists" on
   the lock or the role, follow [this](solutions/boundary/README.md#a-run-that-stopped-half-way).
3. Check that the lock is there, that the subject is the new one, and that the role is back:

   ```sh
   az lock list --subscription <cloud_id> --resource-group factory-<boundary.id> --output table
   az identity federated-credential list --subscription <cloud_id> \
     --resource-group factory-<boundary.id> --identity-name factory-deploy --query "[].subject"
   az role assignment list --subscription <cloud_id> --assignee <deploy_as> --output table
   ```

   The first must show one lock, `ReadOnly`. The last must show four roles, `factory-deploy-<boundary.id>`
   among them.
4. Let the pipeline run again, with the new workflow release.

**Not tried on a real Azure yet.** The first time, also try it in a boundary that nobody uses: during the
ten-minute wait, a deploy that creates something must fail, and the lock must still be there.
