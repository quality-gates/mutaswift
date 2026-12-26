#!/bin/sh
set -eu
get() {
    curl --fail --silent --show-error --location --max-filesize 12000000 "$1" -o "$2"
    echo "$3  $2" | shasum -a 256 -c -
}
get https://github.com/ericodx/swift-mutation-testing/releases/download/v1.7.1/swift-mutation-testing-v1.7.1-macos.tar.gz smt.tar.gz 5799deec1cfc2f99a40e0cefde6285a5671f780b1de65439ed4eec2585f493e7
get https://github.com/muter-mutation-testing/muter/releases/download/17/muter-17-macos-universal.tar.gz muter.tar.gz 77d8fd147fadb25d838e8673cfc78747bf6f17c1b73727197b77c20e3ab54210
tar -xzf smt.tar.gz swift-mutation-testing
tar -xzf muter.tar.gz muter
