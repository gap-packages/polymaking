gap> START_TEST("visual.tst");

# polymake shows the picture in the first of these it finds; the stand-ins only
# leave a file behind
gap> dir := DirectoryTemporary();;
gap> shown := Filename(dir, "shown");;
gap> for viewer in ["sensible-browser", "xdg-open", "chrome", "firefox", "open"] do
>      FileString(Filename(dir, viewer),
>                 Concatenation("#!/bin/sh\ntouch '", shown, "'\n"));
>    od;
gap> wrapper := Filename(dir, "polymake");;
gap> FileString(wrapper, Concatenation("#!/bin/sh\nPATH='", Filename(dir, ""),
>      "':$PATH exec '", PolymakeCommand(), "' \"$@\"\n"));;
gap> Exec(Concatenation("chmod +x '", Filename(dir, ""), "'/*"));
gap> oldcmd := UserPreference("polymaking", "PolymakeCommand");;
gap> SetUserPreference("polymaking", "PolymakeCommand", wrapper);;

#
gap> FileString(Filename(dir, "visual.poly"), StringFile(Filename(
>      DirectoriesPackageLibrary("polymaking", "tst"), "visual.poly")));;
gap> poly := CreatePolymakeObjectFromFile(dir, "visual.poly");
<polymake object. No properties known>
gap> Polymake(poly, "VISUAL");
fail

# the viewer is started in the background
gap> for i in [1..100] do
>      if not IsExistingFile(shown) then MicroSleep(100000); fi;
>    od;
gap> IsExistingFile(shown);
true

#
gap> SetUserPreference("polymaking", "PolymakeCommand", oldcmd);;
gap> STOP_TEST("visual.tst", 1);
