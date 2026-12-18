`examples/setting.voxi` is a filter: it reads `key=value` lines from stdin
and prints the value of the key named by its argument, with exit 0. On a
missing key, a malformed line or bad usage it prints nothing on stdout, one
line on stderr, and exits 1. Both backends behave the same.

  $ voxi build ../../../examples/setting.voxi -o setting
  $ check () {
  >   printf "$1" > input
  >   shift
  >   voxi run ../../../examples/setting.voxi "$@" < input > run.out 2> run.err
  >   echo "run exit $?"
  >   ./setting "$@" < input > native.out 2> native.err
  >   echo "native exit $?"
  >   cmp run.out native.out && cmp run.err native.err
  >   echo "stdout: [$(cat run.out)]"
  >   echo "stderr: [$(cat run.err)]"
  > }

  $ check 'port=8080' port
  run exit 0
  native exit 0
  stdout: [8080]
  stderr: []
  $ check 'host = example.org\n# the port\n\nport = 8080\n' port
  run exit 0
  native exit 0
  stdout: [8080]
  stderr: []
  $ check 'port=8080\r\nhost=a\r\n' host
  run exit 0
  native exit 0
  stdout: [a]
  stderr: []
  $ check 'host=example.org\n' port
  run exit 1
  native exit 1
  stdout: []
  stderr: [setting: missing "port"]
  $ check 'port=8080\nport\n' port
  run exit 1
  native exit 1
  stdout: []
  stderr: [setting: line 2: expected key=value]
  $ check '=8080\n' port
  run exit 1
  native exit 1
  stdout: []
  stderr: [setting: line 1: expected key=value]
  $ check '' port
  run exit 1
  native exit 1
  stdout: []
  stderr: [setting: missing "port"]
  $ check 'port=8080\n'
  run exit 1
  native exit 1
  stdout: []
  stderr: [setting: usage: setting KEY < FILE]
  $ check 'port=8080\n' port host
  run exit 1
  native exit 1
  stdout: []
  stderr: [setting: usage: setting KEY < FILE]

The value is all that reaches stdout, so a shell can use it directly.

  $ port=$(printf 'port=8080\n' | ./setting port) && echo "listening on $port"
  listening on 8080
  $ printf 'host=a\n' | ./setting port || echo "no port, exit $?"
  setting: missing "port"
  no port, exit 1

A read error is reported the same way.

  $ mkdir folder
  $ voxi run ../../../examples/setting.voxi port < folder
  setting: cannot read the input: Is a directory
  [1]
  $ ./setting port < folder
  setting: cannot read the input: Is a directory
  [1]
