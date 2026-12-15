# In a workflow expression, null equals false

GitHub's expression `==` converts mismatched types to numbers before it
compares them, and `null` and `false` both become 0. So
`inputs.dry_run == false` is **true** on any run that has no `dry_run` input:
a push, a pull request, a schedule. It reads as "the box was unticked", and
it is not.

It came up while trying out `cut-release.yml` from a branch. A temporary push
trigger made a run with no inputs, and the guard meant for real releases
fired. The `publish` job was skipped only because an earlier step had failed.

**Test a boolean input by negating it, and pin the event:**
`github.event_name == 'workflow_dispatch' && !inputs.dry_run`. `!null` is
true too, so the event check is the part that keeps other runs out.
