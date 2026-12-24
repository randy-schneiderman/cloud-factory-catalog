# What a state can hold when somebody deleted the lock by hand: the trust that was applied last and the
# wait, but no lock. relock.tftest.hcl runs this first and then the module on the same state.
resource "terraform_data" "trusted" {
  triggers_replace = "an earlier subject"
}

resource "time_sleep" "role_removed" {
  create_duration = "60s"
}
