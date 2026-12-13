# notebook

A notebook for [Bend](https://bend-lang.com), written in Bend. It is like
Jupyter: you write code and text in cells, you run a cell, and you see the
result below it.

## Start

You need `bend` 2 and `clang` on your `PATH`.

```bash
bend notebook/main.bend -o aither-notebook   # build the server
./aither-notebook examples/demo.bend         # open a notebook
```

The server prints an address. Open it in a browser:

```text
Aither Notebook: examples/demo.bend
http://127.0.0.1:8888/?token=31723985033586608291
```

A file that does not exist starts as a new notebook. The first save makes
the file.

The `.bend` files of the directory of the file are the notebooks of the
server. The list in the menu bar opens one; **New** asks for a name and
makes a notebook there. A name has letters, digits, `-`, `_` and `.`, and
ends with `.bend`. The address of a notebook is `/?file=<name>`.

**Caution: do not open a source file of this project (for example
`notebook/notebook.bend`) as a notebook. A save writes the file again in the notebook
format.** Keep your notebooks in their own directory.

The server makes a new token at each start, unless `--token` gives one. A
page that was open before the start asks for the new address at its next
request, and keeps its cells. With `--open`, the server checks no token:
use it only behind a proxy that checks the users (the image of computers
for exe.dev does this).

The page uses relative paths, so a proxy can serve the notebook under a
prefix, for example `/notebook/` (the console of an aither cluster does).

| Option          | Default         | Meaning                           |
| --------------- | --------------- | --------------------------------- |
| `<file>`        | `untitled.bend` | The notebook file.                |
| `--port <n>`    | `8888`          | The port of the server.           |
| `--bend <path>` | `bend`          | The `bend` command that runs cells. |
| `--token <t>`   | a random number | The token of each request.        |
| `--open`        | off             | Check no token. Only behind a proxy that checks the users. |

You can also run the server with no build step. It is slower, and a cell
that runs stops the other requests until it is complete:

```bash
bend notebook/main.bend -- examples/demo.bend --port 8888
```

## Cells

A **code cell** holds Bend code: types, defs and laws. A **text cell** holds
markdown.

- A cell can use the defs of the code cells above it. It cannot use the
  cells below it. Thus the result of a cell depends only on the text of the
  notebook, not on the sequence of your runs.
- A cell with no `main` only checks. The result is `ALL PROOFS CHECK` or the
  error.
- A cell with a `main` shows the value of `main`, or runs it when it is an
  `IO`. Each cell can have its own `main`.
- You do not have to write `import Base`. Other imports can be in any cell.
  A path such as `./math.bend` starts at the directory of the notebook.
- A cell runs in the directory of its notebook. A file path in a cell
  starts there too: `Files.Frame.load("iris.csv")` in `examples/iris.bend`
  reads `examples/iris.csv`, wherever the server started.
- **Run all** runs the code cells from the top, one after the other. A cell
  can read a file that a cell above it wrote (`examples/iris.bend` saves a
  run in one cell and serves it in the next).
- A cell can import a library from the Bend hub. `bend` gets the package at
  the first run:

  ```python
  import bend-kit-csv@0.3.0.1/csv.bend as Csv
  ```
- A cell can import a package of this project with a path from the
  notebook, for example `import ../tensor/tensor.bend as T` in
  `examples/tensor.bend`.
- An error shows the cell and the line. Click the place to go there.

| Key            | Action                                  |
| -------------- | --------------------------------------- |
| `Shift+Enter`  | Run the cell and go to the next cell.   |
| `Ctrl+Enter`   | Run the cell.                           |
| `Ctrl+S`       | Save the notebook.                      |
| `Tab`          | Add two spaces.                         |
| double-click   | Edit a text cell.                       |

**Run all** runs all code cells at the same time.

## The file

A notebook is a Bend file in the "percent" format. It is easy to read and
to compare in git. The file holds no results.

```python
# %% [markdown]
# # A title
# Some text.

# %%
def double(x: U32) -> U32:
  (x * 2 : U32)

# %%
def main() -> U32:
  double(21)
```

- A line that starts with `# %%` starts a cell. With `[markdown]`, it is a
  text cell.
- The lines of a text cell are Bend comments.
- If you type `# %%` in a code cell, the cell divides in two at the next
  run or save.

## How a run works

To run cell *k*, the server makes one Bend program from the code cells 1 to
*k* and gives it to `bend`:

1. Each `import` line moves to the top of the program. A blank line takes
   its place, so the line numbers of the cell stay the same.
2. The `main` of a cell above cell *k* gets the name `Cell<n>.main`.
3. `bend` checks and runs the program. The server changes the line numbers
   in the report of `bend` to the line numbers of the cell.

The program is a temporary file (`.nbrun-<id>.bend`) in the directory of
the notebook. The server removes it after the run. A run stops after 120
seconds.

## The code

| File                | Contents                                                |
| ------------------- | ------------------------------------------------------- |
| `notebook.bend`     | Cells, and the file format.                             |
| `program.bend`      | The program of a cell, and the line map for errors.     |
| `page.bend`         | The page: HTML, markdown, and the CSS and JS of the page. |
| `../http/http.bend` | HTTP requests and responses, and UTF-8 (the `http` package). |
| `main.bend`         | The server: sockets, routes, files, and the runs.       |
| `LAWS.bend`         | The laws that the code must obey.                       |
| `PROOF.bend`        | The proofs of the laws.                                 |

All logic is in Bend. The JavaScript in the page only moves text between the
page and the server.

Run the proofs before each commit:

```bash
bend notebook/PROOF.bend             # must print ALL PROOFS CHECK
bend notebook/PROOF.bend --verdict   # the same check with the proven kernel
```

The laws state these facts:

- `round_trip`: a notebook that goes to the lines of a file and back does
  not change.
- `same_lines`, `find_here`, `find_skip`: the line of an error in the
  program is the correct line of the correct cell.

## Safety

**Warning: a notebook runs code on your machine with your permissions. Open
only notebooks that you trust.**

- The server listens only on `127.0.0.1`.
- Each request must have the token that the server makes at its start.
  Without the token, a page of an other web site cannot run code through
  the server. `--open` turns this off: then the proxy in front must check
  each user.
- The name of a notebook cannot hold `/` or start with `.`, so a request
  cannot read or write a file outside the directory.

## Limits

- Markdown is a small subset: headings, lists, code blocks, paragraphs,
  `code`, **bold** and *italic*. There are no links or images.
- The editor is plain text. It has no syntax colors.
- There is no kernel that stays alive. Each run starts from the top of the
  notebook, so a run of a late cell checks all cells above it again.
