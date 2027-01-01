.PHONY: help up down restart ps logs bootstrap encrypt-secrets decrypt-secrets edit-secrets pull update install-backup install-disk-health install-nut-client reload-prometheus

help:
	@echo ""
	@echo "  make bootstrap           Install Docker, age, sops (run once as sudo)"
	@echo "  make up [s=<service>]    Start all services (or one)"
	@echo "  make down [s=<service>]  Stop all services (or one)"
	@echo "  make restart [s=<svc>]   Restart all services (or one)"
	@echo "  make pull                Pull the digest-pinned images in docker-compose.yml"
	@echo "  make update              git pull + decrypt secrets + pull images + recreate changed containers (after merging a PR)"
	@echo "  make reload-prometheus   Load prometheus.yml changes without a restart"
	@echo "  make ps                  Show container status"
	@echo "  make logs s=<service>    Follow logs (e.g. make logs s=plex)"
	@echo "  make install-backup      Install/enable nightly NVMe->ZFS backup (runs once + restore test)"
	@echo "  make install-disk-health Install/enable 5-min SMART + ZFS pool health metrics (alerts in Grafana)"
	@echo "  make install-nut-client  Shut this host down cleanly on low UPS battery (NUT client of watchdog)"
	@echo "  make decrypt-secrets     Decrypt *.enc -> plaintext (needed after clone/restore)"
	@echo "  make encrypt-secrets     Encrypt plaintext secrets -> *.enc (before committing)"
	@echo "  make edit-secrets f=<f>  Edit an encrypted file in-place (e.g. make edit-secrets f=secrets/grafana.env.enc)"
	@echo ""

bootstrap:
	sudo bash bootstrap.sh

install-backup:
	sudo bash host/nvme-backup/install-nvme-backup.sh

install-disk-health:
	sudo bash host/disk-health/install-disk-health.sh

install-nut-client:
	sudo bash host/nut-client/install-nut-client.sh

up:
	docker compose up -d $(s)

down:
	docker compose down $(s)

restart:
	docker compose restart $(s)

pull:
	docker compose pull

update:
	git pull --ff-only
	$(MAKE) decrypt-secrets
	docker compose pull
	docker compose up -d

reload-prometheus:
	docker compose kill -s HUP prometheus

ps:
	docker compose ps

logs:
	docker compose logs -f $(s)

decrypt-secrets:
	@if grep -q "REPLACE_WITH_YOUR_PUBLIC_KEY" .sops.yaml; then \
		echo "ERROR: .sops.yaml still contains the placeholder key."; \
		echo "  Generate an age key: age-keygen -o ~/.config/sops/age/keys.txt"; \
		echo "  Then paste the public key into .sops.yaml"; \
		exit 1; \
	fi
	@if ! ls secrets/*.enc 1>/dev/null 2>&1; then echo "No encrypted secrets found."; exit 0; fi
	@# cat into place rather than mv: containers bind-mount some of these files, and mv would detach them
	@set -e; tmp=$$(mktemp); trap 'rm -f "$$tmp"' EXIT; \
	for f in secrets/*.enc; do \
		out="$${f%.enc}"; \
		case "$$out" in *.env) t=dotenv;; *.yml) t=yaml;; *) t=binary;; esac; \
		if [ -d "$$out" ]; then echo "ERROR: $$out is a directory (Docker made it). Delete it and run this again."; exit 1; fi; \
		sops --decrypt --input-type $$t --output-type $$t "$$f" > "$$tmp"; \
		if cmp -s "$$tmp" "$$out"; then continue; fi; \
		if [ "$$out" -nt "$$f" ]; then \
			echo "ERROR: $$out has edits that aren't in $$f."; \
			echo "  Keep them: make encrypt-secrets. Discard them: delete $$out. Then run this again."; \
			exit 1; \
		fi; \
		cat "$$tmp" > "$$out"; \
		echo "  $$f -> $$out"; \
	done
	@echo "Done. Plaintext files are gitignored."

encrypt-secrets:
	@if grep -q "REPLACE_WITH_YOUR_PUBLIC_KEY" .sops.yaml; then \
		echo "ERROR: .sops.yaml still contains the placeholder key."; \
		echo "  Generate an age key: age-keygen -o ~/.config/sops/age/keys.txt"; \
		echo "  Then paste the public key into .sops.yaml"; \
		exit 1; \
	fi
	@for f in $$(find secrets -maxdepth 1 \( -name "*.env" -o -name "*.yml" -o -name "*.token" \) ! -name "*.example"); do \
		sops --encrypt "$$f" > "$$f.enc"; \
		echo "  $$f -> $$f.enc"; \
	done
	@echo "Done. Commit the .enc files."

edit-secrets:
	sops $(f)
