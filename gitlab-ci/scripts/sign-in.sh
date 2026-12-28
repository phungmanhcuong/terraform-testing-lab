# Sourced: GitLab's signed token for this job becomes the login of $AWS_ROLE_ARN. No stored AWS keys.
export AWS_WEB_IDENTITY_TOKEN_FILE=/tmp/gitlab-token AWS_ROLE_SESSION_NAME=gitlab-$CI_JOB_ID AWS_REGION=us-east-1
(umask 077; printf %s "$GITLAB_OIDC_TOKEN" >$AWS_WEB_IDENTITY_TOKEN_FILE)
