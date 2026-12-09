DC   = docker compose
# No TTY in CI (GitHub Actions sets CI=true)
NO_TTY = $(if $(CI),-T)
APP  = $(DC) exec $(NO_TTY) main
DB   = $(DC) exec $(NO_TTY) database

# `make art migrate:status` / `make composer "update -W"` pass everything after the first word
# to artisan / composer; the catch-all rule keeps make from treating those words as targets
ifneq (,$(filter art composer,$(firstword $(MAKECMDGOALS))))
ARGS := $(wordlist 2,$(words $(MAKECMDGOALS)),$(MAKECMDGOALS))
%:
	@:
endif

.DEFAULT_GOAL := help
.PHONY: help setup env up stop down down-v restart build logs ps shell \
        install composer-install npm-install composer artisan art \
        assets dev-assets key migrate fresh seed rollback tinker routes cache-clear mysql db-import \
        test lint format rector analyse refactor audit

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "}; {printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}'

# --- Containers ---------------------------------------------------------------

setup: env up install key migrate assets ## First run: .env, containers, dependencies, app key, migrations, front-end build

env: ## Create .env from .env.example if it does not exist yet
	@[ -f .env ] || { cp .env.example .env && echo "Created .env"; }

up: ## Build images (if changed) and start containers in the background
	$(DC) up -d

stop: ## Stop containers without removing them
	$(DC) stop

down: ## Stop and remove containers (database data is kept)
	$(DC) down

down-v: ## DANGER: stop and remove containers AND volumes (deletes database data)
	@read -p "This deletes all database data. Type 'yes' to continue: " ans && [ "$$ans" = yes ]
	$(DC) down -v

restart: ## Restart containers
	$(DC) restart

build: ## Rebuild images from scratch
	$(DC) build --no-cache

logs: ## Follow logs of all containers
	$(DC) logs -f

ps: ## Show container status
	$(DC) ps

shell: ## Open a shell inside the app container
	$(APP) sh

# --- Dependencies -------------------------------------------------------------

install: composer-install npm-install ## Install all PHP and JS dependencies

composer-install: ## Install PHP dependencies from composer.lock
	$(APP) composer install

npm-install: ## Install JS dependencies from package-lock.json (runs on the host)
	npm ci

composer: ## Run any composer command, e.g. make composer "update -W" or make composer c="require foo/bar"
	$(APP) composer $(ARGS) $(c)

artisan: ## Run any artisan command, e.g. make artisan c="migrate:status"
	$(APP) php artisan $(c)

art: ## Short artisan, e.g. make art migrate:status (options after --: make art -- migrate --force)
	$(APP) php artisan $(ARGS)

# --- Front-end (runs on the host) ---------------------------------------------

assets: ## Build front-end assets for production
	npm run build

dev-assets: ## Run the Vite dev server with hot reload
	npm run dev

# --- Laravel / database -------------------------------------------------------

key: ## Generate APP_KEY in .env if it is empty
	$(APP) sh -c 'grep -q "^APP_KEY=." .env || php artisan key:generate'

migrate: ## Run new migrations, keeping existing data
	$(APP) php artisan migrate

fresh: ## Wipe the database and re-seed it with demo data
	$(APP) php artisan migrate:fresh --seed

seed: ## Run the database seeders
	$(APP) php artisan db:seed

rollback: ## Roll back the last batch of migrations
	$(APP) php artisan migrate:rollback

tinker: ## Open Tinker
	$(APP) php artisan tinker

routes: ## List application routes, e.g. make routes c="--path=api"
	$(APP) php artisan route:list --except-vendor $(c)

cache-clear: ## Clear all Laravel caches (config, routes, views, cache)
	$(APP) php artisan optimize:clear

mysql: ## Open a MySQL shell on the project database
	$(DB) sh -c 'MYSQL_PWD="$$MYSQL_ROOT_PASSWORD" mysql -uroot "$$MYSQL_DATABASE"'

# `~` isn't expanded by the shell after `f=`, so expand it here
DUMP = $(patsubst ~/%,$(HOME)/%,$(f))

db-import: ## Import an SQL dump into the project database, e.g. make db-import f=dump.sql
	@test -f "$(DUMP)" || (echo "File not found: '$(f)'. Usage: make db-import f=path/to/dump.sql" && exit 1)
	$(DC) exec -T database sh -c 'MYSQL_PWD="$$MYSQL_ROOT_PASSWORD" mysql -uroot "$$MYSQL_DATABASE"' < "$(DUMP)"

# --- Checks and tests ---------------------------------------------------------

test: ## Run the test suite (in-memory SQLite), e.g. make test c="--filter=ProductTest"
	$(APP) composer test -- --compact $(c)

lint: ## Everything CI's lint job runs: Rector dry-run, Pint check, PHPStan; nothing is written
	$(APP) composer lint

format: ## Fix PHP code style with Pint, e.g. make format c="--dirty" for changed files only
	$(APP) vendor/bin/pint $(c)

rector: ## Preview Rector changes (nothing is written)
	$(APP) vendor/bin/rector process --dry-run

analyse: ## Run PHPStan static analysis
	$(APP) vendor/bin/phpstan analyse --memory-limit=1G

refactor: ## Apply Rector changes and fix code style with Pint
	$(APP) composer refactor

audit: ## Check PHP and JS dependencies for known vulnerabilities
	$(APP) composer audit --abandoned=report
	npm audit --audit-level=high
