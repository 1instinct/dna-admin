#!/bin/bash
export DOCKER_BUILDKIT=0
heroku container:push web --app allrise-dna-admin-prod
