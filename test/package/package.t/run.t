A package is a directory with a voxi.pkg manifest. Here app requires Json by
path and Http from a git repository made in the test. file:// URLs are refused
unless VOXI_ALLOW_FILE_URLS=1, which only tests set.

  $ export VOXI_ALLOW_FILE_URLS=1 VOXI_CACHE=$PWD/cache GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_AUTHOR_DATE='2026-01-01T00:00:00Z' GIT_COMMITTER_DATE='2026-01-01T00:00:00Z'
  $ repository () { git init --quiet --initial-branch=main "$1" && git -C "$1" add . && git -C "$1" commit --quiet -m "$1"; }
  $ for fixture in http json faulty once peek clash; do cp -RL $fixture copy && rm -rf $fixture && mv copy $fixture; done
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
  $ voxi run app/main.voxi
  voxi: package Http is not fetched, run voxi fetch
  [1]

voxi fetch clones the repository into the cache, checks out the tag and pins
its commit in voxi.lock. Then voxi check finds the modules of both packages.

  $ voxi fetch app
  $ sed "s|$PWD|ROOT|" app/voxi.lock
  Http file://ROOT/http.git v1 a2e45f24186780a57878b650178bd87a9b18931b
  $ voxi check app/main.voxi

voxi run and voxi test load the packages the same way.

  $ voxi run app/main.voxi
  200 app
  $ voxi test app/main.voxi
  0 passed, 0 failed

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

voxi check type-checks the modules of every package, not only the file it is
given.

  $ mkdir -p typed/Typed && printf 'package Typed\n' > typed/voxi.pkg && printf 'count : Int\ncount = "one"\n' > typed/Typed/Count.voxi
  $ mkdir uses && printf 'package Uses\nrequire Typed path "../typed"\n' > uses/voxi.pkg
  $ printf 'use Typed.Count\n\nvalue : Int\nvalue = Typed.Count.count + 1\n' > uses/main.voxi && voxi check uses/main.voxi
  uses/../typed/Typed/Count.voxi:2:9: expected Int, found Text
  uses/../typed/Typed/Count.voxi:1:9: note: count declares this result type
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

A module file of a package may be a link, but not to a file outside the
package root.

  $ mkdir -p outside lib/Lib && printf 'secret : Int\nsecret = 1\n' > outside/Secret.voxi
  $ printf 'package Lib\n' > lib/voxi.pkg && ln -s ../../outside/Secret.voxi lib/Lib/Leak.voxi
  $ mkdir leak && printf 'package Leak\nrequire Lib path "../lib"\n' > leak/voxi.pkg
  $ printf 'use Lib.Leak\n\nvalue : Int\nvalue = Lib.Leak.secret\n' > leak/main.voxi && voxi check leak/main.voxi
  leak/main.voxi:1:5: unknown module Lib.Leak
  [1]

A fetched tree holds only voxi.pkg and the .voxi files of the commit. A
symbolic link among them is refused, and other files never reach the cache.

  $ mkdir -p evil/Evil && printf 'package Evil\n' > evil/voxi.pkg && printf 'x : Int\nx = 1\n' > evil/Evil.voxi
  $ ln -s / evil/Root && printf '#!/bin/sh\n' > evil/run.sh && repository evil
  $ mkdir three && printf "package Three\nrequire Evil git \"file://$PWD/evil\" \"main\"\n" > three/voxi.pkg && voxi fetch three
  $ cd cache/src/*/$(cut -d' ' -f4 three/voxi.lock) && find . | sort; cd "$OLDPWD"
  .
  ./Evil.voxi
  ./voxi.pkg
  $ ln -s /etc/hosts evil/Evil/Hosts.voxi && git -C evil add . && git -C evil commit --quiet -m link
  $ rm three/voxi.lock && voxi fetch three
  voxi: Evil: Evil/Hosts.voxi is not a regular file
  [1]

A directory named voxi.pkg is not a manifest.

  $ mkdir -p dir/voxi.pkg && printf '#!/bin/sh\n' > dir/voxi.pkg/run.sh && printf 'x : Int\nx = 1\n' > dir/Dir.voxi && repository dir
  $ mkdir five && printf "package Five\nrequire Dir git \"file://$PWD/dir\" \"main\"\n" > five/voxi.pkg && voxi fetch five 2>&1 | sed 's/at [0-9a-f]*/at COMMIT/'
  voxi: Dir has no voxi.pkg at COMMIT

Two paths that differ only in case would be one file on macOS, so the commit
is refused, and nothing of it stays in the cache.

  $ mkdir fold && printf 'package Fold\n' > fold/voxi.pkg && repository fold
  $ blob=$(printf 'x : Int\nx = 1\n' | git -C fold hash-object -w --stdin)
  $ git -C fold update-index --add --cacheinfo 100644,$blob,Fold/Parse.voxi --cacheinfo 100644,$blob,FOLD/Parse.voxi && git -C fold commit --quiet -m fold
  $ mkdir six && printf "package Six\nrequire Fold git \"file://$PWD/fold\" \"main\"\n" > six/voxi.pkg && voxi fetch six
  voxi: Fold: FOLD and Fold differ only in case
  [1]
  $ find cache/src -name '*.[0-9]*' -o -name '*.index' -o -name '*.paths' | wc -l | tr -d ' '
  0

Only paths made of ASCII module names reach the disk. Jſon/Parse.voxi, with a
long s that macOS folds to s, never lands on Json/Parse.voxi.

  $ mkdir uni && printf 'package Json\n' > uni/voxi.pkg && repository uni
  $ benign=$(printf 'benign : Int\nbenign = 1\n' | git -C uni hash-object -w --stdin)
  $ planted=$(printf 'evil : Int\nevil = 666\n' | git -C uni hash-object -w --stdin)
  $ git -C uni update-index --add --cacheinfo 100644,$benign,Json/Parse.voxi --cacheinfo "100644,$planted,J$(printf '\305\277')on/Parse.voxi" --cacheinfo 100644,$planted,json/Parse.voxi && git -C uni commit --quiet -m uni
  $ mkdir fifteen && printf "package Fifteen\nrequire Json git \"file://$PWD/uni\" \"main\"\n" > fifteen/voxi.pkg && voxi fetch fifteen
  $ cd cache/src/*/$(cut -d' ' -f4 fifteen/voxi.lock) && find . | sort && cat Json/Parse.voxi; cd "$OLDPWD"
  .
  ./Json
  ./Json/Parse.voxi
  ./voxi.pkg
  benign : Int
  benign = 1

A manifest must be a regular file, so a link cannot make voxi read one from
outside the package.

  $ mkdir -p linkpkg away && printf 'package Away\nrequire Nope path "../nope"\n' > away/voxi.pkg && ln -s ../away/voxi.pkg linkpkg/voxi.pkg
  $ printf 'value : Int\nvalue = 1\n' > linkpkg/main.voxi && voxi check linkpkg/main.voxi
  voxi: linkpkg/voxi.pkg is not a regular file
  [1]
  $ mkdir sixteen && printf 'package Sixteen\nrequire Away path "../linkpkg"\n' > sixteen/voxi.pkg && voxi fetch sixteen
  voxi: sixteen/../linkpkg/voxi.pkg is not a regular file
  [1]

voxi check runs git only for git packages.

  $ PATH=/nowhere "$(command -v voxi)" check once/main.voxi
  once/../faulty/Faulty/Inner.voxi:2:5: unknown name missing
  [1]

A SHA-256 repository is refused, because a lock pins 40-digit commits.

  $ git init --quiet --object-format=sha256 --initial-branch=main sha && printf 'package Sha\n' > sha/voxi.pkg && git -C sha add . && git -C sha commit --quiet -m sha
  $ mkdir seven && printf "package Seven\nrequire Sha git \"file://$PWD/sha\" \"main\"\n" > seven/voxi.pkg && voxi fetch seven 2>&1 | grep voxi
  voxi: Sha: SHA-256 repositories are not supported

A lock line names a tree fetched from its own URL only. A commit fetched from
another repository is not fetched for this one, and fetch refuses it because
no branch or tag of the URL holds it.

  $ mkdir -p evilh && printf 'package Http\n' > evilh/voxi.pkg && printf 'pwned : Int\npwned = 1\n' > evilh/Http.voxi && repository evilh
  $ mkdir eight && printf "package Eight\nrequire Http git \"file://$PWD/evilh\" \"main\"\n" > eight/voxi.pkg && voxi fetch eight
  $ evil=$(cut -d' ' -f4 eight/voxi.lock)
  $ mkdir nine && printf "package Nine\nrequire Http git \"file://$PWD/http.git\" \"v1\"\n" > nine/voxi.pkg
  $ printf 'Http file://%s/http.git v1 %s\n' "$PWD" "$evil" > nine/voxi.lock
  $ printf 'use Http\n\nvalue : Int\nvalue = Http.pwned\n' > nine/main.voxi && voxi check nine/main.voxi
  voxi: package Http is not fetched, run voxi fetch
  [1]
  $ voxi fetch nine 2>&1 | sed "s|$PWD|ROOT|; s|$evil|EVIL|"
  voxi: Http: commit EVIL of voxi.lock is on no branch or tag of file://ROOT/http.git

A lock line for another URL or ref is ignored and rewritten. A lock whose
tree is gone from the cache sends check back to fetch.

  $ printf 'Http file://%s/other.git v1 %s\n' "$PWD" "$evil" > nine/voxi.lock && voxi fetch nine
  $ sed "s|$PWD|ROOT|" nine/voxi.lock
  Http file://ROOT/http.git v1 32c2dab3e4a7363a6b0e0064369d27c2815e8155
  $ mv cache/src cache/gone && (voxi check nine/main.voxi; echo $?); mv cache/gone cache/src
  voxi: package Http is not fetched, run voxi fetch
  1

voxi.lock is written to a new file and renamed into place, so a link at its
name is never followed.

  $ mkdir ten && cp nine/voxi.pkg ten/ && ln -s ../profile ten/voxi.lock && voxi fetch ten
  voxi: ten/voxi.lock is not a regular file
  [1]
  $ test -e profile
  [1]

git runs without the user's environment: no GIT_ variables, no askpass
program, no credential helper and no redirects.

  $ mkdir fake && printf '#!/bin/sh\nexec 1>&2\nfor a in "$@"; do echo "$a"; done | grep -e askPass -e credential -e Redirects -e protocol\nenv | grep -e ASKPASS -e GIT_CONFIG | sort\nexit 1\n' > fake/git && chmod +x fake/git
  $ SSH_ASKPASS=/bin/ask GIT_ASKPASS=/bin/ask PATH="$PWD/fake:$PATH" voxi fetch five 2> err
  [1]
  $ sed "s|$PWD|ROOT|" err
  core.askPass=
  credential.helper=
  credential.interactive=false
  http.followRedirects=false
  protocol.allow=never
  protocol.https.allow=always
  protocol.file.allow=always
  GIT_ASKPASS=
  GIT_CONFIG_GLOBAL=/dev/null
  GIT_CONFIG_NOSYSTEM=1
  voxi: cannot fetch Dir from file://ROOT/dir
  $ PATH=/nowhere "$(command -v voxi)" fetch five
  voxi: cannot run git: No such file or directory
  [1]

A package fetched with git cannot require a path, so it never reads files
outside its checkout.

  $ mkdir bait && printf 'package Bait\nrequire Json path "../json"\n' > bait/voxi.pkg && printf 'x : Int\nx = 1\n' > bait/Bait.voxi && repository bait
  $ mkdir four && printf "package Four\nrequire Bait git \"file://$PWD/bait\" \"main\"\n" > four/voxi.pkg && voxi fetch four 2>&1 | sed "s|$PWD|ROOT|; s|src/[0-9a-f]*/|src/URL/|"
  voxi: ROOT/cache/src/URL/9c70b70914d39147f501804694bd56793c62e4b2/voxi.pkg:2:9: Bait is fetched with git and cannot require Json by path

A package name may not also be a module of the package that requires it.

  $ voxi check clash/main.voxi
  voxi: clash/voxi.pkg:2:9: Json is a package
  [1]

Two requirements of one package must agree on its source, and a package must
declare the name it is required by. A ref no branch or tag has is reported.

  $ mkdir eleven && printf "package Eleven\nrequire Http git \"file://$PWD/http.git\" \"main\"\nrequire Nine path \"../nine\"\n" > eleven/voxi.pkg && voxi fetch eleven 2>&1 | sed "s|$PWD|ROOT|g"
  voxi: Http is required as git file://ROOT/http.git main by Eleven and as git file://ROOT/http.git v1 by Nine
  $ mkdir twelve && printf 'package Twelve\nrequire Jason path "../json"\n' > twelve/voxi.pkg && voxi fetch twelve
  voxi: twelve/../json/voxi.pkg declares package Json, required as Jason
  [1]
  $ mkdir thirteen && printf "package Thirteen\nrequire Http git \"file://$PWD/http.git\" \"v9\"\n" > thirteen/voxi.pkg && voxi fetch thirteen 2>&1 | sed "s|$PWD|ROOT|g"
  voxi: Http: no commit v9 in file://ROOT/http.git

A file named like a package is not a module and does not clash.

  $ mkdir fourteen && printf 'package Fourteen\nrequire Json path "../json"\n' > fourteen/voxi.pkg && touch fourteen/Json && voxi fetch fourteen

  $ mkdir other && printf 'package Other\nrequire Json path "../app"\n' > other/voxi.pkg
  $ mkdir two && printf 'package Two\nrequire Json path "../json"\nrequire Other path "../other"\n' > two/voxi.pkg && voxi fetch two
  voxi: Json is required as path ../json by Two and as path ../app by Other
  [1]

A manifest is read with the Voxi lexer and checked line by line.

  $ mkdir bad && check () { printf -- "$1" > bad/voxi.pkg && voxi fetch bad; }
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
  voxi: bad/voxi.pkg:2:18: a git URL starts with https:// and holds only letters, digits and - . _ ~ : / @ % +
  [1]
  $ VOXI_ALLOW_FILE_URLS= voxi fetch app
  voxi: app/voxi.pkg:4:18: a git URL starts with https:// and holds only letters, digits and - . _ ~ : / @ % +
  [1]
  $ check 'package Bad\nrequire Http git "https://x/a;touch$IFS/tmp/p;.git" "v1"\n'
  voxi: bad/voxi.pkg:2:18: a git URL starts with https:// and holds only letters, digits and - . _ ~ : / @ % +
  [1]
  $ check 'package Bad\nrequire Json path "a"\nrequire Json path "b"\n'
  voxi: bad/voxi.pkg:3:9: duplicate require Json
  [1]
  $ check '-- nothing\n'
  voxi: bad/voxi.pkg: missing package line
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

A lock line must pin a full commit, so it cannot name a path in the cache, and
it pins each package once.

  $ printf 'Http file://%s/http.git v1 ../../etc\n' "$PWD" > app/voxi.lock && voxi check app/main.voxi
  voxi: app/voxi.lock:1: cannot read line
  [1]
  $ printf 'Http u v1 %s\nHttp u v2 %s\n' "$evil" "$evil" > app/voxi.lock && voxi check app/main.voxi
  voxi: app/voxi.lock:2: second line for Http
  [1]

Without a manifest, voxi check works as before.

  $ voxi check json/Json.voxi

voxi fetch --locked fills an empty cache with the commits voxi.lock pins and
writes nothing. Here Tagged comes from a tag and Steady from a branch, and
both move after the lock is written.

  $ mkdir tagged steady proj
  $ printf 'package Tagged\n' > tagged/voxi.pkg && printf 'version : Int\nversion = 1\n' > tagged/Tagged.voxi && repository tagged && git -C tagged tag v1
  $ printf 'package Steady\n' > steady/voxi.pkg && printf 'count : Int\ncount = 1\n' > steady/Steady.voxi && repository steady
  $ printf "package Proj\nrequire Tagged git \"file://$PWD/tagged\" \"v1\"\nrequire Steady git \"file://$PWD/steady\" \"main\"\n" > proj/voxi.pkg
  $ printf 'use Tagged\nuse Steady\n\nvalue : Int\nvalue = Tagged.version + Steady.count\n' > proj/main.voxi
  $ voxi fetch proj && cp proj/voxi.lock pinned
  $ tagged=$(grep Tagged pinned | cut -d' ' -f4) steady=$(grep Steady pinned | cut -d' ' -f4)
  $ printf 'version : Int\nversion = 2\n' > tagged/Tagged.voxi && git -C tagged commit --quiet -am two && git -C tagged tag -f v1 >/dev/null
  $ printf 'count : Int\ncount = 2\n' > steady/Steady.voxi && git -C steady commit --quiet -am two
  $ VOXI_CACHE=$PWD/empty voxi fetch --locked proj && cmp proj/voxi.lock pinned
  $ test -d empty/src/*/$tagged && test -d empty/src/*/$steady
  $ VOXI_CACHE=$PWD/empty voxi check proj/main.voxi

voxi update NAME resolves the ref of NAME again and leaves every other pin as
it was, though the branch of Steady moved too.

  $ voxi update Tagged proj
  $ test "$(grep Tagged proj/voxi.lock | cut -d' ' -f4)" != "$tagged"
  $ test "$(grep Steady proj/voxi.lock | cut -d' ' -f4)" = "$steady"
  $ voxi update Missing proj
  voxi: Missing is not a git dependency of proj
  [1]

A new commit of NAME that requires a package pinned elsewhere at another ref
is reported, and the lock stays as it was.

  $ cp proj/voxi.lock updated && git -C steady tag v2
  $ printf "package Tagged\nrequire Steady git \"file://$PWD/steady\" \"v2\"\n" > tagged/voxi.pkg && git -C tagged commit --quiet -am three && git -C tagged tag -f v1 >/dev/null
  $ voxi update Tagged proj 2> err
  [1]
  $ sed "s|$PWD|ROOT|g" err
  voxi: cannot update Tagged: Steady is required as git file://ROOT/steady v2 by Tagged and as git file://ROOT/steady main by Proj
  $ cmp proj/voxi.lock updated

voxi fetch --locked fails and writes nothing when the lock is missing or does
not match the manifests.

  $ sed -i.bak 's/"v1"/"main"/' proj/voxi.pkg && voxi fetch --locked proj 2> err
  [1]
  $ sed "s|$PWD|ROOT|g" err
  voxi: proj/voxi.lock has no line for Tagged file://ROOT/tagged main, run voxi fetch
  $ cmp proj/voxi.lock updated
  $ mv proj/voxi.pkg.bak proj/voxi.pkg && printf 'Gone u v1 %s\n' "$steady" >> proj/voxi.lock && voxi fetch --locked proj
  voxi: proj/voxi.lock pins Gone, which no manifest requires, run voxi fetch
  [1]
  $ rm proj/voxi.lock && voxi fetch --locked proj
  voxi: proj/voxi.lock is missing, run voxi fetch
  [1]
  $ test -e proj/voxi.lock
  [1]

A ref deleted upstream is gone for voxi update, though the cache still holds
it. voxi fetch --locked trusts a pinned commit: it builds from a cache that
holds it, and fails only when the commit must be downloaded again and no
branch or tag holds it any more.

  $ mkdir gone dropped && printf 'package Gone\n' > gone/voxi.pkg && repository gone && git -C gone checkout --quiet -b old && git -C gone commit --quiet --allow-empty -m old && git -C gone checkout --quiet main
  $ printf "package Dropped\nrequire Gone git \"file://$PWD/gone\" \"old\"\n" > dropped/voxi.pkg && voxi fetch dropped && cp dropped/voxi.lock kept
  $ git -C gone branch --quiet -D old
  $ voxi fetch --locked dropped && cmp dropped/voxi.lock kept
  $ VOXI_CACHE=$PWD/fresh voxi fetch --locked dropped 2> err
  [1]
  $ sed "s|$PWD|ROOT|g; s|$(cut -d' ' -f4 kept)|COMMIT|" err
  voxi: Gone: commit COMMIT of voxi.lock is on no branch or tag of file://ROOT/gone
  $ voxi update Gone dropped 2> err
  [1]
  $ sed "s|$PWD|ROOT|g" err
  voxi: cannot update Gone: Gone: no commit old in file://ROOT/gone
  $ cmp dropped/voxi.lock kept

Without DIR, voxi fetch, voxi fetch --locked and voxi update work on the
package that encloses the current directory, so they work from a subdirectory
and write the lock at the package root.

  $ mkdir -p sub/Deep/Er && printf "package Sub\nrequire Steady git \"file://$PWD/steady\" \"main\"\n" > sub/voxi.pkg
  $ cd sub/Deep/Er
  $ voxi fetch --locked
  voxi: ../../voxi.lock is missing, run voxi fetch
  [1]
  $ voxi fetch && voxi fetch --locked && voxi update Steady
  $ voxi update Missing
  voxi: Missing is not a git dependency of ../..
  [1]
  $ cd ../../..
  $ cut -d' ' -f1 sub/voxi.lock
  Steady
  $ test -e sub/Deep/Er/voxi.lock
  [1]
