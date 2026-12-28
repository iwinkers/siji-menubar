#!/bin/bash
export PATH="/opt/homebrew/bin:$PATH"
cd /tmp/sjb50
bash build_noicon.sh > /tmp/b50.log 2>&1
echo "DONE rc=$?" > /tmp/b50.done
