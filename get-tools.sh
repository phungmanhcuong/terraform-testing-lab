#!/bin/bash
# Downloads Terraform, TFLint and Trivy for this system (Linux or macOS) into bin/ and checks each file. Installs nothing.
set -euo pipefail; cd "$(dirname "$0")"; mkdir -p bin; D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
os=$(uname -s | tr '[:upper:]' '[:lower:]'); case $(uname -m) in x86_64|amd64) cpu=amd64 tcpu=64bit;; aarch64|arm64) cpu=arm64 tcpu=ARM64;; *) echo "no tools for this processor"; exit 1;; esac
case $os in linux) tos=Linux;; darwin) tos=macOS;; *) echo "only Linux and macOS"; exit 1;; esac
get() { # get <base url> <file> <checksum file> <program>
  curl -sSfL -o "$D/$2" "$1/$2"; curl -sSfL -o "$D/sums" "$1/$3"
  want=$(awk -v f="$2" '$2==f{print $1}' "$D/sums"); got=$(openssl dgst -sha256 -r "$D/$2" | cut -d' ' -f1)
  [ -n "$want" ] && [ "$want" = "$got" ] || { echo "$2: wrong checksum"; exit 1; }; echo "$2: OK"
  case $2 in *.zip) unzip -qo "$D/$2" "$4" -d bin;; *) tar xzf "$D/$2" -C bin "$4";; esac; }
get https://releases.hashicorp.com/terraform/1.17.3 "terraform_1.17.3_${os}_$cpu.zip" terraform_1.17.3_SHA256SUMS terraform
get https://github.com/terraform-linters/tflint/releases/download/v0.66.0 "tflint_${os}_$cpu.zip" checksums.txt tflint
get https://github.com/aquasecurity/trivy/releases/download/v0.77.0 "trivy_0.77.0_$tos-$tcpu.tar.gz" trivy_0.77.0_checksums.txt trivy
