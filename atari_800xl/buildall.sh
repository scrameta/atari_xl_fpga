#!/bin/bash

# ./buildall.sh [cores built at the same time, over all boards, default 6]
JOBS=${1:-6}
if ! [[ $JOBS =~ ^[1-9][0-9]*$ ]]; then
   echo "Usage: $0 [jobs]"
   exit 1
fi

cd "$(dirname "$0")" || exit 1

BASEPATH=/bin:/usr/bin
QUARTUS13=/home/markw/altera/13.0sp1/quartus/bin
QUARTUS25=/home/markw/intelFPGA_lite/25.1std/quartus/bin:/home/markw/intelFPGA_lite/25.1std/quartus/sopc_builder/bin/

function maxjobs {
   while [ `jobs -r | wc -l` -ge $JOBS ]
   do
      sleep 1
   done
}

# Each variant of the board takes one of the $JOBS slots
function build {
   local variant
   for variant in `cd $1 && ./build.sh LIST`
   do
      maxjobs
      (cd $1 && exec ./build.sh $variant) &
   done
}

# The biggest cores go first, so that no long build is left to run alone at the end

export PATH=${BASEPATH}:${QUARTUS25}
build eclaireXL_ITX
build chameleon2
#maxjobs; (cd sockit && ./build.sh) &

export PATH=${BASEPATH}:${QUARTUS13}
#build de1
build chameleon
#maxjobs; (cd replay && ./build.sh > build.log 2> build.err) &
build mist
build mcc216
build mcctv
#maxjobs; (cd papilioduo && ./build.sh ALL) &
#maxjobs; (cd aeon_lite && ./build.sh ALL) &
build mist_5200
#build de1_5200
build mcc216_5200
build mcctv_5200

wait
