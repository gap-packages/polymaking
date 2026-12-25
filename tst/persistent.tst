gap> START_TEST("persistent.tst");
gap> oldpersist := UserPreference("polymaking", "PolymakePersistent");;

# the same answers either way
gap> results := [];; p := fail;;
gap> for persist in [true, false] do
>      SetUserPreference("polymaking", "PolymakePersistent", persist);
>      POLYMAKING_StopServer();
>      p := CreatePolymakeObject();;
>      AppendPointlistToPolymakeObject(p, [[1/4,1/75],[1/37,1/62],[1/91,1/24],[1/3,1/30]]);
>      Add(results, List(["N_VERTICES","VOLUME","VERTICES","FACETS","BOUNDED"],
>                        kw -> Polymake(p, kw)));
>    od;
gap> results[1] = results[2];
true

# rule preferences reach polymake in both modes. polymake compiles the helper
# script differently under --script than when the persistent process reads it,
# so this needs exercising both ways.
gap> oldprefs := UserPreference("polymaking", "PolymakePreferences");;
gap> SetUserPreference("polymaking", "PolymakePreferences",
>                      ["*.convex_hull beneath_beyond"]);;
gap> prefres := [];;
gap> for persist in [true, false] do
>      SetUserPreference("polymaking", "PolymakePersistent", persist);
>      POLYMAKING_StopServer();
>      Add(prefres, Polymake(p, "N_VERTICES" : PolymakeNolookup));
>    od;
gap> prefres;
[ 4, 4 ]
gap> SetUserPreference("polymaking", "PolymakePreferences", oldprefs);;
gap> POLYMAKING_StopServer();

# a server is started on demand, and only when asked for
gap> SetUserPreference("polymaking", "PolymakePersistent", false);;
gap> POLYMAKING_StopServer();
gap> q := CreatePolymakeObject();;
gap> AppendPointlistToPolymakeObject(q, [[0,0],[1,0],[0,1]]);
gap> Polymake(q, "N_VERTICES");
3
gap> POLYMAKING_STATE.server = fail;
true
gap> SetUserPreference("polymaking", "PolymakePersistent", true);;
gap> Polymake(q, "VOLUME" : PolymakeNolookup);
1/2
gap> POLYMAKING_STATE.server = fail;
false

# a polymake that has gone away is replaced rather than reported
gap> CloseStream(POLYMAKING_STATE.server);
gap> Polymake(q, "N_VERTICES" : PolymakeNolookup);
3
gap> POLYMAKING_STATE.server = fail;
false

# polymake dying between two calls goes unnoticed
gap> SIGNAL_CHILD_IOSTREAM(POLYMAKING_STATE.server![1], 9);
gap> MicroSleep(200000);
gap> Polymake(q, "N_VERTICES" : PolymakeNolookup);
3

# a call which cannot be carried out must not wait forever
gap> POLYMAKING_RunServer(FullFilenameOfPolymakeObject(q), ["DIM"], "/no/such/dir/x");
true

# An interrupted call is abandoned rather than started again. This stand-in for
# polymake needs 2 seconds for each evaluation, and logs it.
gap> dir := DirectoryTemporary();;
gap> log := Filename(dir, "log");;
gap> slow := Filename(dir, "polymake");;
gap> FileString(log, "");;
gap> FileString(slow, Concatenation("#!/bin/sh\n",
>      "while [ \"$1\" != -- ] && [ $# -gt 0 ]; do shift; done\n",
>      "[ $# -gt 0 ] && { echo '{\"version\":\"4.0\"}' > \"$2\"; exit; }\n",
>      "while read -r line; do\n",
>      "case $line in *polymaking_eval*) echo x >> '", log, "'; sleep 2;; esac\n",
>      "echo ", POLYMAKING_DONE, "\ndone\n"));;
gap> Exec(Concatenation("chmod +x '", slow, "'"));
gap> oldcmd := UserPreference("polymaking", "PolymakeCommand");;
gap> SetUserPreference("polymaking", "PolymakeCommand", slow);;
gap> Exec(Concatenation("(until [ -s '", log, "' ]; do sleep 0.1; done; ",
>      "kill -INT $PPID) > /dev/null 2>&1 &"));
gap> r := CreatePolymakeObject();;
gap> SilentNonInteractiveErrors := true;;  # Test stops if it sees an interrupt
gap> CALL_WITH_CATCH(Polymake, [r, "VOLUME"])[1];
false
gap> SilentNonInteractiveErrors := false;;
gap> StringFile(log);
"x\n"

# its marker is still to come, so it must not serve the next call
gap> abandoned := POLYMAKING_STATE.server;;
gap> POLYMAKING_RunServer("file", ["DIM"], Filename(dir, "result"));
true
gap> IsIdenticalObj(abandoned, POLYMAKING_STATE.server);
false
gap> StringFile(log);
"x\nx\n"
gap> SetUserPreference("polymaking", "PolymakeCommand", oldcmd);;
gap> Polymake(q, "VOLUME" : PolymakeNolookup);
1/2

# strings reaching perl are quoted, whatever they contain
gap> POLYMAKING_PerlString("a\"b\\c$d@e");
"\"a\\\"b\\\\c\\$d\\@e\""
gap> POLYMAKING_PerlList(["x", "y"]);
"[\"x\",\"y\"]"
gap> POLYMAKING_Bool(true);
"1"
gap> POLYMAKING_Bool(false);
"0"

#
gap> SetUserPreference("polymaking", "PolymakePersistent", oldpersist);;
gap> STOP_TEST("persistent.tst", 1);
