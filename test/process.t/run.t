`Process.run` closes every descriptor it opens, in the parent and in the
child: 300 runs fit under a limit of 32 open files, and the child sees no
descriptor above 2, not even one that `sari` itself inherited. A split
build, where the runner sits in owner.c, behaves the same.

  $ sari build --debug descriptors.sari -o descriptors
  $ sari build --jobs 4 descriptors.sari -o descriptors-four
  $ (ulimit -n 32; sari run descriptors.sari)
  end
  $ (ulimit -n 32; ./descriptors)
  end
  $ (ulimit -n 32; ./descriptors-four)
  end
  $ (exec 7</dev/null; sari run descriptors.sari)
  end
  $ (exec 7</dev/null; ./descriptors)
  end
  $ (exec 7</dev/null; ./descriptors-four)
  end

A `sari` started with SIGCHLD ignored still reaps its children and sees
how they ended. `run` sets SIGCHLD to its default only while a child runs:
the child gets the ignored action back, and so does `sari` afterwards, so a
second child inherits it too. Started normally, both children see the
default.

  $ cc -o sigchld sigchld.c
  $ sari build --debug sigchld.sari -o sigchld-native
  $ sari build --jobs 4 sigchld.sari -o sigchld-four
  $ ./sigchld sari run sigchld.sari
  first: exited 0, ignored
  second: exited 0, ignored
  $ ./sigchld ./sigchld-native
  first: exited 0, ignored
  second: exited 0, ignored
  $ ./sigchld ./sigchld-four
  first: exited 0, ignored
  second: exited 0, ignored
  $ sari run sigchld.sari
  first: exited 0, default
  second: exited 0, default
  $ ./sigchld-native
  first: exited 0, default
  second: exited 0, default
