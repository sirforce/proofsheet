# Deployment

```mermaid
flowchart LR
  client[Client] --> lb[Load balancer]
  lb --> a1[Atlas 1]
  lb --> a2[Atlas 2]
  a1 --> cache[(Cache)]
  a2 --> cache
```

## Checklist

1. Store the API key in your secrets manager.
2. Run two instances behind a load balancer.
3. Turn on health checks at `/healthz`.

## Rolling back

Keep the previous image tagged and redeploy it; Atlas is stateless.
