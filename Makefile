FLUTTER ?= flutter
GO ?= go

.PHONY: help app-get app-test app-run controller-run controller-test controller-build agent-run agent-test agent-build test

help:
	@printf '%s\n' \
		'Targets:' \
		'  app-get           Resolve Flutter dependencies' \
		'  app-test          Run Flutter tests' \
		'  app-run           Run Flutter app' \
		'  controller-run    Run Go controller' \
		'  controller-test   Run controller tests' \
		'  controller-build  Build controller binary' \
		'  agent-run         Run Go agent' \
		'  agent-test        Run agent tests' \
		'  agent-build       Build agent binary' \
		'  test              Run available test suites'

app-get:
	cd app/piradiohub_flutter && $(FLUTTER) pub get

app-test:
	cd app/piradiohub_flutter && $(FLUTTER) test

app-run:
	cd app/piradiohub_flutter && $(FLUTTER) run

controller-run:
	cd controller && $(GO) run ./cmd/piradiohub-controller --config ../examples/controller.yaml

controller-test:
	cd controller && $(GO) test ./...

controller-build:
	cd controller && $(GO) build -o ../bin/piradiohub-controller ./cmd/piradiohub-controller

agent-run:
	cd agent && $(GO) run ./cmd/piradiohub-agent --config ../examples/agent.yaml

agent-test:
	cd agent && $(GO) test ./...

agent-build:
	cd agent && $(GO) build -o ../bin/piradiohub-agent ./cmd/piradiohub-agent

test: app-test controller-test agent-test
