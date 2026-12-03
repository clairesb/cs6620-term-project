# Dockerized Services
Docker containers are stored https://hub.docker.com/repository/docker/clairesb/pentest/general and https://hub.docker.com/repository/docker/clairesb/sast/general. Image versions are tagged with github commit ids and tagged releases are progressively marked latest.

The containers need two environment variables to run properly on fargate:
`AUDIT_BUCKET`: the bucket where the logs will be written
`AWS_REGION`: was always us-east-1 for me
Both of these environment variables should be set via terraform.

Run `terraform apply -var "image_tag=[tag_goes_here]"` to deploy my test infrastructure: an ALB so that each of the services have static IPs, which forwards traffic to the services themselves (deployed on fargate clusters, one task each). DO NOT USE THIS INFRASTRUCTURE IN PROD!

To test locally: run
`docker compose -f docker-compose.yaml -f docker-compose.local.yaml up --build -d`
once you've made a bucket called test-bucket (I did mine with localstack thusly)
`AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_REGION=us-east-1   aws --endpoint-url=http://localhost:4566 s3 mb s3://test-bucket`
note that the horrible testing credentials, 'test' and 'test', are hard coded into docker-compose.local.yaml. You can then send curl commands to localhost:3001 for pentest and localhost:3002 for sast.

Run build_lambda.sh to build a zip that we can then hand over to terraform to send up as the source code for a function that will write from s3 to our postgresdb.