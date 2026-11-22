serial.txt / j4.txt: full outputs of `bash tests/run_all.sh` and `-j 4` (126 files, all passed); *.time: wall times; load.txt: load averages (start/end of j4, then serial).
serial-vs-j4.diff: summary block and file header order, timings stripped: identical.
serial-vs-j4-bodies.diff: per-test output bodies differ only where tests use random seeds (positions, counts); two serial runs of test_brute.gd also differ from each other.
The import section differs because the first run (j4) registered global classes after a cache change; not a parallel effect.
fixture-test.txt: output of tests/test_run_all_parallel.sh (incl. INT/TERM cases).
