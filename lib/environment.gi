#############################################################################
##
#W environment.gi            polymaking Package      Marc Roeder
##
##  

##
##
#Y   Copyright (C) 2006 Marc Roeder 
#Y 
#Y This program is free software; you can redistribute it and/or 
#Y modify it under the terms of the GNU General Public License 
#Y as published by the Free Software Foundation; either version 2 
#Y of the License, or (at your option) any later version. 
#Y 
#Y This program is distributed in the hope that it will be useful, 
#Y but WITHOUT ANY WARRANTY; without even the implied warranty of 
#Y MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the 
#Y GNU General Public License for more details. 
#Y 
#Y You should have received a copy of the GNU General Public License 
#Y along with this program; if not, see <https://www.gnu.org/licenses/>.
##
SetInfoLevel(InfoPolymaking,1);

# hap and hapcryst use shims reported at level 2; a message shown by default
# would make their tests fail
BindGlobal("POLYMAKING_InfoDeprecatedAt", function(level, name, replacement)
    Info(InfoObsolete, level, "`", name, "` is deprecated, use ", replacement,
         " instead.");
end);

BindGlobal("POLYMAKING_InfoDeprecated", function(name, replacement)
    POLYMAKING_InfoDeprecatedAt(1, name, replacement);
end);


InstallMethod(SetPolymakeCommand,[IsString],
        function(command)
    POLYMAKING_InfoDeprecated("SetPolymakeCommand",
        "SetUserPreference(\"polymaking\", \"PolymakeCommand\", command)");
    if POLYMAKING_ResolveCommand(command) = fail then
        ErrorNoReturn("polymake command must exist and be executable");
    fi;
    SetUserPreference("polymaking", "PolymakeCommand", command);
end);


InstallMethod(SetPolymakeDataDirectory,[IsDirectory],
        function(dir)
    POLYMAKING_InfoDeprecated("SetPolymakeDataDirectory",
        "SetUserPreference(\"polymaking\", \"PolymakeDataDirectory\", path)");
    SetUserPreference("polymaking", "PolymakeDataDirectory", Filename(dir, ""));
end);


##
## Running polymake. Everything goes through lib/pm.pl, which writes its result
## to a file, as polymake prints messages of its own.
##
## Starting polymake takes most of a second, almost all of it for loading the
## rules of an application. So one process is kept, which reads perl code from a
## pipe and prints a marker line whenever it is done.
##
BindGlobal("POLYMAKING_DONE", "__polymaking_done__");

# perl double quoted string literal
BindGlobal("POLYMAKING_PerlString", function(str)
    local out, c;
    out := "\"";
    for c in str do
        if c in "\\\"$@" then
            Add(out, '\\');
        fi;
        Add(out, c);
    od;
    Add(out, '\"');
    return out;
end);

BindGlobal("POLYMAKING_Bool", b -> String(Number([b], x -> x = true)));

BindGlobal("POLYMAKING_PerlList",
        l -> Concatenation("[", JoinStringsWithSeparator(
                List(l, POLYMAKING_PerlString), ","), "]"));


# Wait for the marker. Returns false if polymake died. This polls, as an
# interrupt by the user has no effect while GAP blocks in reading.
BindGlobal("POLYMAKING_MAX_POLL_MICROSECONDS", 10000);

BindGlobal("POLYMAKING_AwaitDone", function(stream)
    local line, pause;

    pause := 100;
    while true do
        line := ReadAllLine(stream);
        if line = fail then
            if IsEndOfStream(stream) then
                return false;
            fi;
            MicroSleep(pause);
            pause := Minimum(2*pause, POLYMAKING_MAX_POLL_MICROSECONDS);
            continue;
        fi;

        line := Chomp(line);
        if line = POLYMAKING_DONE then
            return true;
        fi;
        Info(InfoPolymaking, 2, line);
    od;
end);


BindGlobal("POLYMAKING_StopServer", function()
    if POLYMAKING_STATE.server <> fail then
        if not IsClosedStream(POLYMAKING_STATE.server) then
            CloseStream(POLYMAKING_STATE.server);
        fi;
        POLYMAKING_STATE.server := fail;
        POLYMAKING_STATE.serverBusy := false;
    fi;
end);


# The settings baked into a running polymake: its config path and quiet flag are
# fixed when it starts, and rule preferences cannot be withdrawn once applied.
# Changing any of them means starting again.
BindGlobal("POLYMAKING_ServerSettings", function()
    return [ PolymakeCommand(),
             UserPreference("polymaking", "PolymakeConfigPath"),
             UserPreference("polymaking", "PolymakeQuiet"),
             UserPreference("polymaking", "PolymakePreferences") ];
end);


BindGlobal("POLYMAKING_StartServer", function()
    local cmd, stream, prelude;

    cmd := PolymakeCommand();
    if cmd = fail then
        return fail;
    fi;
    stream := InputOutputLocalProcess(POLYMAKING_TempDirectory("scratch"), cmd,
                      ["--config-path",
                       UserPreference("polymaking", "PolymakeConfigPath"), "-"]);
    if stream = fail then
        return fail;
    fi;

    # with arguments, pm.pl would take itself to be in one shot mode
    prelude := Concatenation(
        "{ local @ARGV; do ", POLYMAKING_PerlString(
                Filename(DirectoriesPackageLibrary("polymaking"), "pm.pl")), " } ",
        "polymaking_setup(",
        POLYMAKING_PerlString(POLYMAKING_ScratchFile("stderr.txt")), ", ",
        POLYMAKING_Bool(UserPreference("polymaking", "PolymakeQuiet")), "); ",
        "print ", POLYMAKING_PerlString(POLYMAKING_DONE), ", \"\\n\";");

    if WriteLine(stream, prelude) = fail
       or not POLYMAKING_AwaitDone(stream) then
        CloseStream(stream);
        return fail;
    fi;
    POLYMAKING_STATE.server := stream;
    POLYMAKING_STATE.serverSettings := POLYMAKING_ServerSettings();
    return stream;
end);


BindGlobal("POLYMAKING_Result", function(resfile, errfile, status)
    local err, res;
    err := StringFile(errfile);
    if err = fail then
        err := "";
    fi;
    if err <> "" then
        Info(InfoPolymaking, 2, Chomp(err));
    fi;
    res := StringFile(resfile);
    if res = fail then
        return rec(status := status, stderr := err, result := fail);
    fi;
    return rec(status := status, stderr := err, result := JsonStringToGap(res));
end);


# Let the persistent polymake evaluate <keywords>. Returns fail if there is none,
# so that the caller has to start polymake for this call.
BindGlobal("POLYMAKING_RunServer", function(objfile, keywords, resfile)
    local args, call, attempt, stream, done;

    if UserPreference("polymaking", "PolymakePersistent") <> true then
        return fail;
    fi;

    args := Concatenation(
        [ POLYMAKING_PerlString(resfile),
          POLYMAKING_PerlString(POLYMAKING_ScratchFile("stderr.txt")),
          POLYMAKING_PerlString(objfile),
          POLYMAKING_PerlList(UserPreference("polymaking", "PolymakePreferences")) ],
        List(keywords, POLYMAKING_PerlString));

    # without the eval, an error would skip the marker
    call := Concatenation("eval { polymaking_eval(",
        JoinStringsWithSeparator(args, ", "), ") }; print ",
        POLYMAKING_PerlString(POLYMAKING_DONE), ", \"\\n\";");

    # the second attempt is for polymake dying during the first
    for attempt in [1, 2] do
        stream := POLYMAKING_STATE.server;
        if stream <> fail
           and (POLYMAKING_STATE.serverBusy
                or IsClosedStream(stream) or IsEndOfStream(stream)
                or POLYMAKING_STATE.serverSettings <> POLYMAKING_ServerSettings()) then
            POLYMAKING_StopServer();
            stream := fail;
        fi;
        if stream = fail then
            stream := POLYMAKING_StartServer();
            if stream = fail then
                return fail;
            fi;
        fi;

        # Stays set if the user interrupts this and quits. The marker still to
        # come would be taken for that of the next call.
        POLYMAKING_STATE.serverBusy := true;
        done := WriteLine(stream, call) <> fail and POLYMAKING_AwaitDone(stream);
        POLYMAKING_STATE.serverBusy := false;
        if done then
            return true;
        fi;
        POLYMAKING_StopServer();
    od;
    return fail;
end);


InstallGlobalFunction(POLYMAKING_Run, function(dir, args)
    local cmd, errfile, resfile, scriptarg, p, out, status, err, res;

    cmd := PolymakeCommand();
    if cmd = fail then
        UpdatePolymakeFailReason("no usable polymake executable configured");
        ErrorNoReturn("polymake not found; set it via SetUserPreference(",
                "\"polymaking\", \"PolymakeCommand\", <path>)");
    fi;

    errfile := POLYMAKING_ScratchFile("stderr.txt");
    resfile := POLYMAKING_ScratchFile("result.json");
    RemoveFile(errfile);
    RemoveFile(resfile);

    # args is [objfile, keyword...], or ["--version"]
    if Length(args) > 1 and POLYMAKING_RunServer(args[1], args{[2..Length(args)]},
                                                 resfile) = true then
        res := POLYMAKING_Result(resfile, errfile, 0);
        if res.result = fail or not IsBound(res.result.needs_own_process) then
            return res;
        fi;
    fi;

    scriptarg := ["--config-path", UserPreference("polymaking","PolymakeConfigPath"),
                  "--script", Filename(DirectoriesPackageLibrary("polymaking"), "pm.pl"),
                  "--stderr", errfile];
    if UserPreference("polymaking","PolymakeQuiet") = true then
        Add(scriptarg, "--quiet");
    fi;
    for p in UserPreference("polymaking","PolymakePreferences") do
        Append(scriptarg, ["--prefer", p]);
    od;
    Append(scriptarg, ["--", resfile]);
    Append(scriptarg, args);

    out := OutputTextNone();
    status := Process(dir, cmd, InputTextNone(), out, scriptarg);
    CloseStream(out);

    return POLYMAKING_Result(resfile, errfile, status);
end);


InstallGlobalFunction(PolymakeVersion, function()
    local cmd, r;

    cmd := PolymakeCommand();
    if POLYMAKING_STATE.version <> fail and POLYMAKING_STATE.versionCommand = cmd then
        return POLYMAKING_STATE.version;
    fi;

    r := POLYMAKING_Run(DirectoryCurrent(), ["--version"]);
    if r.result = fail or not IsBound(r.result.version) then
        return fail;
    fi;
    POLYMAKING_STATE.version := r.result.version;
    POLYMAKING_STATE.versionCommand := cmd;
    return POLYMAKING_STATE.version;
end);


BindGlobal("POLYMAKING_MIN_VERSION", "4.0");

# an error rather than a warning, as polymake 3 cannot read the JSON files at all
InstallGlobalFunction(POLYMAKING_CheckVersion, function()
    local v;
    v := PolymakeVersion();
    if v = fail then
        ErrorNoReturn("could not determine the polymake version; check that ",
                PolymakeCommand(), " works");
    elif not CompareVersionNumbers(v, POLYMAKING_MIN_VERSION) then
        ErrorNoReturn("polymaking needs polymake ", POLYMAKING_MIN_VERSION,
                " or newer, but this is polymake ", v);
    fi;
end);

# a stream does not survive into another session
CallAndInstallPostRestore(function()
    POLYMAKING_STATE.server := fail;
end);

InstallAtExit(POLYMAKING_StopServer);


if PolymakeCommand() = fail then
    Info(InfoWarning, 1, "polymake command not found; set it via ",
         "SetUserPreference(\"polymaking\", \"PolymakeCommand\", <path>)");
fi;


####
### 
##  Handling of last fail reason:
#
InstallValue(POLYMAKE_LAST_FAIL_REASON,"");

InstallMethod(UpdatePolymakeFailReason,[IsString],
        function(reason)
    MakeReadWriteGlobal("POLYMAKE_LAST_FAIL_REASON");
    POLYMAKE_LAST_FAIL_REASON:=reason;
    MakeReadOnlyGlobal("POLYMAKE_LAST_FAIL_REASON");
end);

