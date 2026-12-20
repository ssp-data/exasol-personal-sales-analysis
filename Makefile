# Sales analytics on Exasol Personal — a declarative data stack in one file.
#
#   make all      CSV on disk -> star schema -> data marts you can ask about
#   make ask      what to ask, and where
#   make profile  what the engine did with your query
#
#   Optional, after `make all`:
#   make federate CRM in PostgreSQL, queried in place (virtual schema VS_CRM)
#   make semantic one governed model over both (Semantic Views, SEM_SALES)
#
SHELL := /usr/bin/env bash
.DEFAULT_GOAL := help

PROFILE   ?= starter-kit
CSV       ?= data/E-Commerce Sales Analytics.csv
RAW_TABLE ?= RAW_SALES.SALES_ORDERS
CRED_DIR  := $(HOME)/.exasol-starter-kit/credentials
PW_FILE   ?= $(firstword $(wildcard $(CRED_DIR)/personal_sys_password $(CRED_DIR)/nano_sys_password))

export EXASOL_PASSWORD  ?= $(shell cat "$(PW_FILE)" 2>/dev/null)
export DBT_PROFILES_DIR := $(CURDIR)/transform

# The kit keeps its exapump profile in its own store, not in ~/.exapump.
KIT_EXAPUMP := $(HOME)/.exasol-starter-kit/exapump/config.toml
ifneq ($(wildcard $(KIT_EXAPUMP)),)
export EXAPUMP_CONFIG ?= $(KIT_EXAPUMP)
endif

# The external source for `make federate`: PostgreSQL in a local container.
# Inside the database, localhost is the database itself, so it reaches this
# computer by the container engine's host name.
ENGINE   ?= $(shell command -v podman || command -v docker)
CRM_HOST ?= $(if $(findstring podman,$(ENGINE)),host.containers.internal,host.docker.internal)
CRM_PORT ?= 5433
CRM_PW   := build/crm.pw

DBT := uv run --quiet dbt
SQL := exapump sql -p $(PROFILE)

## ---------------------------------------------------------------------------

help: ## Show this help
	@echo "Sales analytics on Exasol Personal"
	@echo
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) \
		| awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-10s\033[0m %s\n", $$1, $$2}'
	@echo
	@echo "  Metrics and marts live in stack.yaml. Everything else is plain SQL."

all: setup check render load transform grants verify ## Run the whole stack, start to finish
	@echo
	@echo "Done. Now run 'make ask'."

setup: ## Create the Python environment (uv)
	@uv sync --quiet
	@echo "env ready: $$($(DBT) --version 2>/dev/null | head -2 | tail -1 | xargs)"

check: ## Confirm the database is up and the tools are installed
	@command -v uv       >/dev/null || { echo "uv not found — https://docs.astral.sh/uv/"; exit 1; }
	@command -v exapump  >/dev/null || { echo "exapump not found — install the Exasol starter kit"; exit 1; }
	@test -n "$(EXASOL_PASSWORD)" || { echo "no password at $(PW_FILE)"; exit 1; }
	@$(SQL) "SELECT 1" >/dev/null 2>&1 || { echo "database not reachable — try 'exakit start'"; exit 1; }
	@echo "database up, tools present"

render: ## Compile stack.yaml into dbt marts and the semantic metrics
	@uv run --quiet python engine/render.py

load: ## Create the raw table and load the CSV
	@$(SQL) < sql/01_raw_schema.sql 2>&1 | tail -1
	@mkdir -p build
	@tr -d '\r' < "$(CSV)" > "build/source.csv"   # the file ships with CRLF line endings
	@exapump upload -p $(PROFILE) -t $(RAW_TABLE) "build/source.csv"

transform: ## Build staging, the star schema, and the marts with dbt-exasol
	@$(DBT) build --project-dir transform

grants: ## Give the MCP user read-only access
	@$(SQL) < sql/02_grants.sql 2>&1 | tail -1

verify: ## Assert the numbers add up, and show the indexes Exasol built itself
	@$(SQL) < sql/03_verify.sql

profile: ## Profile a mart query and print what the engine actually did
	@$(SQL) < sql/04_profile.sql

ask: ## Show what to ask, and where
	@echo
	@echo "  The marts are live. Now open the agent of choice — Claude Code, Codex,"
	@echo "  Cursor — with the 'exasol' MCP server connected, and ask your questions."
	@echo
	@echo "  Example questions and the full mart catalogue: serve/questions.md"
	@echo
	@cat serve/questions.md

crm: ## Start the external source: a PostgreSQL "CRM" in a container
	@command -v "$(ENGINE)" >/dev/null || { echo "podman or docker needed for the CRM container"; exit 1; }
	@mkdir -p build && test -s $(CRM_PW) || (umask 077; openssl rand -hex 16 | tr -d '\n' > $(CRM_PW))
	@$(ENGINE) start sales-crm >/dev/null 2>&1 || $(ENGINE) run -d --name sales-crm -p $(CRM_PORT):5432 \
		-e POSTGRES_USER=crm -e POSTGRES_DB=crm -e POSTGRES_PASSWORD_FILE=/run/secrets/pw \
		-v "$(CURDIR)/$(CRM_PW):/run/secrets/pw:ro,Z" \
		-v "$(CURDIR)/federation/crm.sql:/docker-entrypoint-initdb.d/crm.sql:ro,Z" \
		docker.io/library/postgres:17-alpine >/dev/null
	@for i in $$(seq 30); do $(ENGINE) exec sales-crm psql -U crm -d crm -tAc "SELECT 1 FROM customers LIMIT 1" 2>/dev/null | grep -q 1 && break; sleep 1; done
	@echo "CRM up: PostgreSQL on port $(CRM_PORT), $$($(ENGINE) exec sales-crm psql -U crm -d crm -tAc 'SELECT count(*) FROM customers') customers"

federate: crm ## Query the local demo CRM in place from Exasol (virtual schema VS_CRM, no TLS)
	@# Local demo only: uses a throwaway container, generated password, and tls=disable.
	@# For a real database, use `exakit connect postgresql` with TLS and a read-only user.
	@exakit connect postgresql --name crm --set host=$(CRM_HOST) --set port=$(CRM_PORT) \
		--set database=crm --set schema=public --set user=crm --set tls=disable \
		--password-file $(CRM_PW) --yes
	@$(SQL) "SELECT COUNT(*) AS CRM_CUSTOMERS_SEEN_FROM_EXASOL FROM VS_CRM.CUSTOMERS"

semantic: render ## Publish the semantic model SEM_SALES.ORDERS (Semantic Views add-on)
	@$(SQL) "SELECT 1 FROM SEMANTIC_CATALOG.PRODUCT_VERSION" >/dev/null 2>&1 \
		|| { echo "Semantic Views not installed — run: exakit marketplace semantic-views"; exit 1; }
	@$(SQL) "SELECT 1 FROM VS_CRM.CUSTOMERS LIMIT 1" >/dev/null 2>&1 \
		|| { echo "VS_CRM not found — run: make federate"; exit 1; }
	@$(SQL) "EXECUTE SCRIPT SEMANTIC_ADMIN.DROP_MODEL('sales')" >/dev/null 2>&1 || true
	@set -o pipefail; cat semantic/01_model.sql semantic/02_metrics.sql semantic/03_publish.sql | $(SQL) | tail -3
	@$(SQL) < semantic/try.sql

docs: ## Browse the model docs in a browser
	@$(DBT) docs generate --project-dir transform && $(DBT) docs serve --project-dir transform

clean: ## Drop both schemas — the stack is disposable
	@$(SQL) "EXECUTE SCRIPT SEMANTIC_ADMIN.DROP_MODEL('sales')" >/dev/null 2>&1 || true
	@$(SQL) "DROP SCHEMA IF EXISTS SALES CASCADE" | tail -1
	@$(SQL) "DROP SCHEMA IF EXISTS RAW_SALES CASCADE" | tail -1
	@rm -rf build/source.csv transform/target transform/logs   # keeps build/crm.pw for the CRM container

clean-crm: ## Remove the semantic model, VS_CRM and the CRM container
	@$(SQL) "EXECUTE SCRIPT SEMANTIC_ADMIN.DROP_MODEL('sales')" >/dev/null 2>&1 || true
	@exakit source remove crm --yes || true
	@$(ENGINE) rm -f sales-crm >/dev/null 2>&1 || true
	@rm -f $(CRM_PW)

.PHONY: help all setup check render load transform grants verify profile ask crm federate semantic docs clean clean-crm
