# Archived 100 MHz quote implementation

These five frozen files reproduce the first packet replay. The [measurement record](../../evidence/quote100/board.json) gives the RTL hashes and the [fixture manifest](../../evidence/quote100/ready.json) identifies the original preparation script. This is separate from the single-lane prepared-feature design one directory above.

To reconstruct this build, start from a **disposable, clean copy** of the repository. At that copy's root use Windows CMD to restore the five files to their original locations. Run only the local replay targets on this snapshot. Its old Tcl file was never qualified for the Ethernet configuration.

```cmd
for %f in (prepare.py run.py build.tcl engine.v replay.v) do copy /Y "baseline\quote100\%f" "path\%f"
quote.cmd prepare
quote.cmd build
```

For offline simulation inputs use `quote.cmd prepare --synthetic` in place of the full preparation. The original build attempted 150 and 125 MHz before falling back to 100 MHz. To request just the archived frequency from a Vivado command prompt after preparation, use `vivado -mode batch -source path/build.tcl -tclargs 100`. That direct Tcl invocation omits the wrapper's board selection record. Use the normal build wrapper for serial verification. Program its selected packet.bit, then run `quote.cmd board COM3`. At 100 MHz the expected first and last cycle stamps are 11 and 4106. A new route can give different slack.
