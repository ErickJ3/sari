A package is a directory with a voxi.pkg manifest. Here app requires Json by
path and Http from a git repository made in the test. file:// URLs are refused
unless VOXI_ALLOW_FILE_URLS=1, which only tests set.

  $ export VOXI_ALLOW_FILE_URLS=1 VOXI_CACHE=$PWD/cache GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_AUTHOR_DATE='2026-01-01T00:00:00Z' GIT_COMMITTER_DATE='2026-01-01T00:00:00Z'
  $ repository () { git init --quiet --initial-branch=main "$1" && git -C "$1" add . && git -C "$1" commit --quiet -m "$1"; }
  $ cp -RL http copy && rm -rf http && mv copy http
  $ repository http && git -C http tag v1
  $ git clone --quiet --bare http http.git
  $ cat > app/voxi.pkg <<PKG
  > -- The application.
  > package App
  > require Json path "../json"
  > require Http git "file://$PWD/http.git" "v1"
  > PKG

Before voxi fetch, the git package is not in the cache.

  $ voxi check app/main.voxi
  voxi: package Http is not fetched, run voxi fetch
  [1]

voxi fetch clones the repository into the cache, checks out the tag and pins
its commit in voxi.lock. Then voxi check finds the modules of both packages.

  $ voxi fetch app
  $ sed "s|$PWD|ROOT|" app/voxi.lock
  Http file://ROOT/http.git v1 a2e45f24186780a57878b650178bd87a9b18931b
  $ voxi check app/main.voxi

A moved tag does not change the build while the lock pins the old commit.
Without the lock, fetch follows the tag again.

  $ old=$(cut -d' ' -f4 app/voxi.lock)
  $ printf "extra : Int\nextra = 1\n" > http/Http/Extra.voxi
  $ git -C http add . && git -C http commit --quiet -m more && git -C http tag -f v1 >/dev/null && git -C http push --quiet --force ../http.git v1
  $ voxi fetch app
  $ test "$(cut -d' ' -f4 app/voxi.lock)" = "$old"
  $ rm app/voxi.lock && voxi fetch app
  $ test "$(cut -d' ' -f4 app/voxi.lock)" != "$old"

Json.Parse names one module from inside its package and from outside, so an
error in it is reported once.

  $ voxi check once/main.voxi
  once/../faulty/Faulty/Inner.voxi:2:5: unknown name missing
  [1]

Only the module named like the package and the modules under its directory
are reachable from outside. Private.voxi at the root of Json is not.

  $ voxi check peek/main.voxi
  peek/main.voxi:1:5: unknown module Json.Private
  peek/main.voxi:1:19: unknown module Private
  [1]

A symbolic link to a directory is never a directory of modules, so lookup
never leaves a package root through one.

  $ ln -s ../json/Json linked/Link && voxi check linked/main.voxi
  linked/main.voxi:1:5: unknown module Link.Parse
  [1]

A fetched repository brings only its manifest and its .voxi files, and its
symbolic links arrive as plain files, so they point nowhere.

  $ mkdir -p evil/Evil && printf 'package Evil\n' > evil/voxi.pkg && printf 'x : Int\nx = 1\n' > evil/Evil.voxi
  $ ln -s / evil/Root && ln -s /etc/hosts evil/Evil/Hosts.voxi
  $ repository evil
  $ mkdir three && printf "package Three\nrequire Evil git \"file://$PWD/evil\" \"main\"\n" > three/voxi.pkg && voxi fetch three
  $ cd cache/src/$(cut -d' ' -f4 three/voxi.lock) && find . | sort && test ! -L Evil/Hosts.voxi && cat Evil/Hosts.voxi; echo; cd "$OLDPWD"
  .
  ./Evil
  ./Evil.voxi
  ./Evil/Hosts.voxi
  ./voxi.pkg
  /etc/hosts

A package fetched with git cannot require a path, so it never reads files
outside its checkout.

  $ mkdir bait && printf 'package Bait\nrequire Json path "../json"\n' > bait/voxi.pkg && printf 'x : Int\nx = 1\n' > bait/Bait.voxi && repository bait
  $ mkdir four && printf "package Four\nrequire Bait git \"file://$PWD/bait\" \"main\"\n" > four/voxi.pkg && voxi fetch four 2>&1 | sed "s|$PWD|ROOT|"
  voxi: ROOT/cache/src/9c70b70914d39147f501804694bd56793c62e4b2/voxi.pkg:2:9: Bait is fetched with git and cannot require Json by path

A package name may not also be a module of the package that requires it.

  $ voxi check clash/main.voxi
  voxi: clash/voxi.pkg:2:9: Json is a package
  [1]

Two requirements of one package must agree on its source.

  $ mkdir other && printf 'package Other\nrequire Json path "../app"\n' > other/voxi.pkg
  $ mkdir two && printf 'package Two\nrequire Json path "../json"\nrequire Other path "../other"\n' > two/voxi.pkg && voxi fetch two
  voxi: Json is required as path ../json by Two and as path ../app by Other
  [1]

A manifest is read with the Voxi lexer and checked line by line.

  $ mkdir bad && check () { printf "$1" > bad/voxi.pkg && voxi fetch bad; }
  $ check 'package Bad\nrequire json path "x"\n'
  voxi: bad/voxi.pkg:2:9: expected a package name
  [1]
  $ check 'package Text\n'
  voxi: bad/voxi.pkg:1:9: Text is a standard module
  [1]
  $ check 'package Bad\nversion "1.0"\n'
  voxi: bad/voxi.pkg:2:1: expected package or require
  [1]
  $ check 'package Bad\nrequire Json path "/etc"\n'
  voxi: bad/voxi.pkg:2:19: a package path must be relative
  [1]
  $ check 'package Bad\nrequire Http git "http://example.com/x.git" "v1"\n'
  voxi: bad/voxi.pkg:2:18: a git URL must start with https://
  [1]
  $ VOXI_ALLOW_FILE_URLS= voxi fetch app
  voxi: app/voxi.pkg:4:18: a git URL must start with https://
  [1]
  $ check 'package Bad\nrequire Http git "https://example.com/x.git" "v1/../main"\n'
  voxi: bad/voxi.pkg:2:46: a git ref is letters, digits, . _ / and -, without .. or a leading -
  [1]
  $ check 'package Bad\nrequire Http git "https://example.com/x.git" "--upload-pack=x"\n'
  voxi: bad/voxi.pkg:2:46: a git ref is letters, digits, . _ / and -, without .. or a leading -
  [1]
  $ check 'package Bad\nrequire Http path "{x}"\n'
  voxi: bad/voxi.pkg:2:19: expected a text without escapes or interpolation
  [1]

A lock line must pin a full commit, so it cannot name a path in the cache.

  $ printf 'Http file://%s/http.git v1 ../../etc\n' "$PWD" > app/voxi.lock && voxi check app/main.voxi
  voxi: app/voxi.lock:1: cannot read line
  [1]

Without a manifest, voxi check works as before.

  $ voxi check json/Json.voxi
