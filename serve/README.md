# serve

A server that gives predictions from the model of a recorded run (`track`).
It loads the run once at the start and answers over HTTP. The package
imports Base, `http`, `frame`, `tensor`, `learn` and `track`.

```bash
bend track/demo/train.bend -- runs           # train on Iris and record a run
bend serve/main.bend -o aither-serve
./aither-serve --runs runs --port 8200       # the last run, or --run <id>
```

```text
aither serve: run 1796787581-299657161
http://127.0.0.1:8200/predict
```

```bash
printf '5.1,3.5,1.4,0.2\n6.7,3.0,5.2,2.3\n' | curl -s --data-binary @- http://127.0.0.1:8200/predict
```

```json
{"run":"1796787581-299657161","predictions":[{"class":0,"name":"Iris-setosa","probabilities":[0.9823866,0.017612858,5.3232475e-7]},{"class":2,"name":"Iris-virginica","probabilities":[0.00058776647,0.19877307,0.80063915]}]}
```

```bash
printf '5.1,3.5,1.4\n' | curl -s --data-binary @- http://127.0.0.1:8200/predict
```

```json
{"error":"row 1 has 3 features; the model takes 4"}
```

| Request | Answer |
| --- | --- |
| `GET /health` | `ok` |
| `GET /` | The run, the count of features, the class names. |
| `POST /predict` | The body: one row of features on each line, as CSV. The answer: for each row, the class, its name and the probability of each class. An error is status 400 with `{"error": ...}`. |

The class names come from the run: `track` records them as the text
params `class 0`, `class 1`, ... (`Run.classes`). A run with no names
gives each class its number.

## In a program or a notebook

`serve/server.bend` has the parts of `main.bend` that other programs use:

- `Serve.load(dir, id, port)` loads the run `id` of `dir`, or its last run
  when `id` is empty.
- `Serve.ask(cfg, rows)` starts the server for one request on
  `127.0.0.1:port`, sends the rows to `POST /predict` with the client of
  `http`, and gives the answer. The last cell of `examples/iris.bend` uses
  it: a notebook cell cannot keep a server running after its end.

## Laws and checks

```bash
bend serve/PROOF.bend   # the laws
bend serve/check.bend   # the parser, the errors, JSON, and Iris
```

- `body_round_trip`: the rows that a client writes (`Body.text`) are the
  rows that the server reads (`Body.read`). It uses the CSV round trip of
  `frame`, and takes as a hypothesis that each number comes back from its
  text (as `track` does).
- `width_error`: a row with the wrong count of features gives an error
  with its row number, the count that the model takes and the count that
  it has.
- `answers_count`: the answer has one prediction for each row.

`check.bend` trains on Iris and checks:

- one flower gets a class name and three probabilities;
- three measurements give the error with the count 4;
- the server gives the 30 test rows the classes of the model.

## Limits

- One model in one server. No authentication: the server listens on
  127.0.0.1 only. A proxy in front can check users (as on exe.dev).
- Numbers as text: F32.show writes them, so a probability can look like
  `5.3232475e-7` (valid JSON). `inf` and `nan` become `null`.
- A request can be 1 MB, and the rows are lists: fine for a few thousand
  rows per request.
