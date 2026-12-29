# Local gates mirror CI (SPEC AC-1). On Windows run from Git Bash or WSL.
ENV ?= dev
TF_DIR := infra/envs/$(ENV)

.PHONY: help lint test scan validate plan packet check

help:
	@echo "make lint | test | scan | validate | plan ENV=dev | packet R=R1 S='3 5' | check"

lint:
	terraform fmt -check -recursive infra
	tflint --chdir=infra/bootstrap && tflint --chdir=$(TF_DIR)
	ruff check . && ruff format --check .

test:
	pytest -q

scan:
	checkov --config-file .checkov.yaml --skip-download
	gitleaks detect --no-banner --redact

validate:
	terraform -chdir=infra/bootstrap init -backend=false -input=false >/dev/null && terraform -chdir=infra/bootstrap validate
	terraform -chdir=infra/bootstrap test
	terraform -chdir=$(TF_DIR) init -backend=false -input=false >/dev/null && terraform -chdir=$(TF_DIR) validate
	terraform -chdir=$(TF_DIR) test

plan:
	terraform -chdir=$(TF_DIR) init -input=false -backend-config=backend.hcl
	terraform -chdir=$(TF_DIR) plan -input=false -no-color -out=tf.plan
	mkdir -p out && terraform -chdir=$(TF_DIR) show -no-color tf.plan > out/plan.txt

check: lint validate test scan

# Build the Author -> Critic packet: make packet R=R1 S="3 5"
packet:
	bash scripts/make_packet.sh $(R) "$(S)"
