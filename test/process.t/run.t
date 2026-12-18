`Process.run` closes every descriptor it opens, in the parent and in the
child: 300 runs fit under a limit of 32 open files, and the child sees no
descriptor above 2, not even one that `voxi` itself inherited.

  $ voxi build --debug descriptors.voxi -o descriptors
  $ (ulimit -n 32; voxi run descriptors.voxi)
  end
  $ (ulimit -n 32; ./descriptors)
  end
  $ (exec 7</dev/null; voxi run descriptors.voxi)
  end
  $ (exec 7</dev/null; ./descriptors)
  end

A `voxi` started with SIGCHLD ignored still reaps its children and sees
how they ended. `run` sets SIGCHLD to its default only while a child runs:
the child gets the ignored action back, and so does `voxi` afterwards, so a
second child inherits it too. Started normally, both children see the
default.

  $ cc -o sigchld sigchld.c
  $ voxi build --debug sigchld.voxi -o sigchld-native
  $ ./sigchld voxi run sigchld.voxi
  first: exited 0, ignored
  second: exited 0, ignored
  $ ./sigchld ./sigchld-native
  first: exited 0, ignored
  second: exited 0, ignored
  $ voxi run sigchld.voxi
  first: exited 0, default
  second: exited 0, default
  $ ./sigchld-native
  first: exited 0, default
  second: exited 0, default
