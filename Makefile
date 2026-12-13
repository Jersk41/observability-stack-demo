.PHONY: up down logs validate load load-slow load-error clean

DURATION ?= 120

up:
	docker compose up -d --build

down:
	docker compose down

logs:
	docker compose logs -f --tail=100

validate:
	./scripts/validate.sh

load:
	./scripts/load.sh normal $(DURATION)

load-slow:
	./scripts/load.sh slow $(DURATION)

load-error:
	./scripts/load.sh error $(DURATION)

clean:
	docker compose down -v --remove-orphans
