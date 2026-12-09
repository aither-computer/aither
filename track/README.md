# track

Records of experiments. A run holds the parameters of a training, the
metrics at each step, and the trained model. The records are files in a
directory. The package imports Base, `frame` (for the CSV format), `tensor`
and `learn`.

```bash
bend track/demo/train.bend -- runs      # train on Iris, record the run
bend track/demo/predict.bend -- runs    # load the model of the last run
```

```text
run 1796785466-582802560: saved
classes 1 2 2 2 0 1 0 2 2 0 2 0 2 0 2 0 0 0 2 1 0 1 1 1 0 2 2 2 1 1
run 1796785466-582802560
classes 1 2 2 2 0 1 0 2 2 0 2 0 2 0 2 0 0 0 2 1 0 1 1 1 0 2 2 2 1 1
```

The second program loads the model from the file and gives the same
classes to the 30 test rows. Run both from the root of the repository:
they read `examples/iris.csv`.

## The file

A run is the file `<dir>/<id>.run`, CSV with one row for each part. A
person can read it, and git can compare it:

```text
"run","1796785466-582802560","iris softmax","1796785466"
"param","classes","num","3"
"param","rate","num","0.1"
"param","data","text","examples/iris.csv"
"metric","loss","0","1.0986116"
"metric","accuracy","500","1"
"tensor","w","2","3","4","0.54672515","1.349572", ...
"tensor","b","1","3","0.27430826","0.28244293","-0.55675113"
```

- `run`: the id, the name and the start (seconds since 1970-01-01 UTC).
- `param`: a name, `num` or `text`, and the value.
- `metric`: a name, the step and the value.
- `tensor`: a name, the rank, the shape, then the data.

The file `<dir>/index` lists the ids, one on each line, in the order of
their first save: Base has no list of a directory.

## The defs

| Def | Result |
| --- | --- |
| `Run.new(id, name, start)` | A run with no parts. |
| `Run.num`, `Run.text`, `Run.metric`, `Run.series`, `Run.tensor` | The run with one more part. `series` gives the values of the steps 0, 1, 2 and on. |
| `Run.lasts(r)` | The metric of the last step of each name. |
| `Run.classes(r, names)`, `Run.class_names(r)` | The run with the class names of its model (text params `class 0`, `class 1`, ...), and the names back. `serve` names each class with them. |
| `Run.write(r)`, `Run.read(text)` | The text of a run file, and the run of a text. |
| `Run.exact(r)` | True when each number of the run comes back from its text. |
| `Track.start(name)` | A new run (IO): the start of now, and an id from it and a random number. |
| `Track.save(dir, r)`, `Track.load(dir, id)` | Write and read a run file, and the index (IO). |
| `Track.ids(dir)`, `Track.list(dir)` | The ids, and one line for each run with its last metrics (IO). |
| `Track.fit(r, config, fit)` | The run with a fit of `learn`: its settings, the loss of each step, and the tensors `w` and `b`. |
| `Track.model(r)` | The model of `learn` of a run. Each tensor must fit its shape. |

## Laws and checks

```bash
bend track/PROOF.bend    # the laws: must print ALL PROOFS CHECK
bend track/check.bend    # the values: each line must start with ok
```

- `round_trip`: a run that is written and then read does not change. The
  text fields can hold any text, with commas, quotes and line ends. The
  checker does not compute `F32.show` and `F32.read`, so the law takes as
  a hypothesis that each number of the run comes back from its text
  (`Fits.run`). The proof uses the round trip of the CSV of `frame`.
- `series_count`: a series gives one metric for each value.

`check.bend` tests the hypothesis at run time (`Run.exact`), writes and
reads a run with hard text and numbers, and records an Iris fit: the model
of the loaded run makes the same predictions as the model of the fit.

## Limits

- A number is text in the file, as `F32.show` writes it. All F32 values
  tested so far come back with the same bits; `inf` and `nan` are not
  tested. A model of many tensors makes long lines.
- The CSV printer and parser of `frame` recurse once for each character.
  In the root `check.bend` (all packages in one program), a run of 300
  steps overflowed the machine stack of `bend check.bend`; the check of
  track uses 100 steps. The same run alone, or in a native build (`-o`),
  works.
- The whole file is read in one step, as a `String`: slow for a large
  model.
- There is no lock: two programs that save to one directory at the same
  time can lose a line of the index.
- `Track.start` reads the time with the program `date`.
