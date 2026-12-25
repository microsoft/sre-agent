# Latency queries for ${serviceName}

Application Insights queries. Adjust the time range to the incident window.

## Request duration percentiles

```kusto
requests
| where timestamp > ago(1h)
| where cloud_RoleName == "${serviceName}"
| summarize p50 = percentile(duration, 50), p95 = percentile(duration, 95), p99 = percentile(duration, 99)
    by bin(timestamp, 5m)
| order by timestamp asc
```

## Slowest operations

```kusto
requests
| where timestamp > ago(1h)
| where cloud_RoleName == "${serviceName}"
| summarize p95 = percentile(duration, 95), count() by operation_Name
| top 10 by p95 desc
```

## Dependency time per operation

```kusto
dependencies
| where timestamp > ago(1h)
| where cloud_RoleName == "${serviceName}"
| summarize p95 = percentile(duration, 95), failures = countif(success == false), count() by type, target
| top 10 by p95 desc
```
