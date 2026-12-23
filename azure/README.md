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

## Lift the lock on the factory's group

`boundary` puts the read-only lock `factory` on the group `factory-<boundary.id>`. A run that changes
something in that group, such as a new `deploy_subject`, fails until the lock is lifted.

1. **Stop the team's pipeline**, and let running jobs end. Without the lock, the deploy identity can change
   its own trust and the settings of the state storage.
2. Delete the lock:

   ```sh
   az lock delete --subscription <cloud_id> --resource-group factory-<boundary.id> --name factory
   ```

3. Apply the `boundary` root. It makes the changes and puts the lock back.
4. Check that the lock is there, then let the pipeline run again:

   ```sh
   az lock list --subscription <cloud_id> --resource-group factory-<boundary.id> --output table
   ```

If the apply fails, the lock may be missing. Apply again before the pipeline runs.
