---
section: players
---
- The route planner no longer measures every place's walk to the target again
  when a new flight master or inn comes into reach or a measure goes stale: it
  keeps the walks it has found and measures only the places it is missing, and
  no more than once every 30 seconds for the same target, so less frame time
  goes to route measuring while you ride.
