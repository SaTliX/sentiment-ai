IMAGE_NAME = sentiment-ai

.PHONY: build test run stop clean

build:
	docker build --target runtime -t $(IMAGE_NAME):latest .

test:
	docker build --target test -t $(IMAGE_NAME):test .
	docker run --rm $(IMAGE_NAME):test

run: build
	docker compose up -d

stop:
	docker compose down

clean: stop
	docker rmi $(IMAGE_NAME):latest $(IMAGE_NAME):test || true
