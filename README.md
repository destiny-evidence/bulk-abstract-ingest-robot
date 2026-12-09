# Bulk abstract ingest robot

Boosts abstract coverage in the [DESTinY Open Search index](https://github.com/destiny-evidence/destiny-repository) by taking large result sets exported from academic databases (currently Scopus) and offering their abstracts to references that are missing one — or whose current abstract looks broken.

This is a deliberately pragmatic, **temporary** measure until the proper ingestion flow with full deduplication and data fusion is in place: records are matched by identifier only, existing references are enhanced (never created), and nothing fancy happens beyond a plausibility check that the source record really is the same paper and its abstract adds something new.

## How it works

Three small runner processes work through the pipeline, coordinating only via a Postgres metadata cache and the repository itself — every step is tracked in the database, so any runner can crash and resume where it left off:

1. **Queue runner** — streams JSONL export files from Azure blob storage into the cache, with checkpoints.
2. **Match runner** — looks records up in the repository by the configured identifier (DOI by default), filters out implausible matches and duplicates, and requests enhancements for what's left. A record it cannot parse is flagged and parked, not fatal.
3. **Enhance runner** — picks up repository-approved batches and submits the abstract (plus the untouched raw metadata) as enhancements.

```plain
academic database export   ──▶   blob storage  ──▶ [queue]  ──▶  Postgres cache
         [enhance] ◀── approved batches ◀── DESTinY repository ◀── [match] ◀──┘
```

## Documentation

Full motivation, architecture, data model, enhancement rules, and configuration live in the [documentation](docs/docs/index.md).

Quick start:

```sh
uv sync
# fill in robot + keycloak credentials
cp .config/.env.example .config/.env.secret
# Postgres + match + enhance + queue runners
docker compose --env-file .config/.env.secret up --build

# In case docker is not picking up configured variables, this helps in debugging:
docker compose --env-file .config/.env.secret config

# Run individual services
docker compose --env-file .config/.env.secret up postgres
docker compose --env-file .config/.env.secret up monitoring
docker compose --env-file .config/.env.secret up sql-cron
docker compose --env-file .config/.env.secret up queue
docker compose --env-file .config/.env.secret up match
docker compose --env-file .config/.env.secret up enhance
```

Run documentation locally:

```sh
uv run zensical serve --config-file docs/zensical.toml --dev-addr localhost:8050
```

Run terraform config check locally:

```sh
# Run terraform checks
docker run --rm -v "$PWD/infra:/workspace" -w /workspace hashicorp/terraform:latest sh -c "terraform init -backend=false && terraform fmt -check -diff && terraform validate"

# Run TFLint
docker run --rm -v "$PWD/infra:/workspace" -w /workspace ghcr.io/terraform-linters/tflint:latest

# Run Trivy Security Scan
docker run --rm -v "$PWD/infra:/workspace" -w /workspace aquasec/trivy:latest config .
```

## Deploying in VM

Current terraform setup is not working. Given this is a temporary project, it's easier to use the docker compose setup in a VM.

```sh
# Create resource group
az group create --name rg-abstract-transfer-vm --location westeurope

# Provision a VM
az vm create \
  --resource-group rg-abstract-transfer-vm \
  --name vm-abstract-transfer-run \
  --image Ubuntu2404 \
  --size Standard_B2als_v2 \
  --admin-username azureuser \
  --generate-ssh-keys \
  --os-disk-size-gb 64 \
  --storage-sku Standard_LRS \
  --custom-data cloud-init.yaml \
  --public-ip-sku Standard

# Open ports
#az vm open-port --resource-group rg-abstract-transfer-vm --name vm-abstract-transfer-run --port 80 --priority 1010

# Get VM ready
IP=$(az vm show -d -g rg-abstract-transfer-vm -n vm-abstract-transfer-run --query publicIps -o tsv)
ssh azureuser@$IP "git clone https://github.com/destiny-evidence/bulk-abstract-ingest-robot.git"
scp -r .config/ azureuser@$IP:~/bulk-abstract-ingest-robot
ssh azureuser@$IP
% cd bulk-abstract-ingest-robot
% vim .config/.env.secret
% docker compose --env-file .config/.env.secret up --build
# if there's a postgres-permission error, briefly start this:
% docker compose --env-file .config/.env.secret up postgres
# Connect to db (depending on your .env settings)
% psql -h 0.0.0.0 -U pguser -d references -p 5435
# add a transfer link
> insert into search_ingest (ingest_id, azure_link, is_queueing, is_queued, checkpoint_bytes, checkpoint_rows) values (gen_random_uuid(), 'https://academicapis.blob.core.windows.net/query-results/11/responses.jsonl?st=2026-12-02T19%3A22%3A59Z&se=2026-12-16T19%3A27%3A59Z&sp=rl&sv=2026-10-06&sr=c&sig=TCV???f8%3D', false, false, 0, 0);
% exit
```
