use csv::{ReaderBuilder, StringRecord};
use maud::{DOCTYPE, Markup, PreEscaped, html};

// The proxy supplies the origin. A network-path reference, backslash or
// browser-stripped control character could otherwise send the token off-site.
fn local_path(path: &str) -> bool {
    path.starts_with('/')
        && !path.starts_with("//")
        && !path.contains(['\\', '?', '#'])
        && !path.contains(char::is_control)
}

#[derive(Default)]
struct Facts {
    cluster: Option<StringRecord>,
    machines: Vec<StringRecord>,
    links: Vec<StringRecord>,
    packages: Vec<StringRecord>,
}

impl Facts {
    fn read(data: &[u8]) -> Self {
        let mut facts = Self::default();
        let mut reader = ReaderBuilder::new()
            .has_headers(false)
            .flexible(true)
            .from_reader(data);
        for row in reader.records().flatten() {
            match (row.get(0), row.len()) {
                (Some("cluster"), 5) if facts.cluster.is_none() => facts.cluster = Some(row),
                (Some("machine"), 5) => facts.machines.push(row),
                (Some("link"), 4) if local_path(&row[2]) => facts.links.push(row),
                (Some("package"), 3) => facts.packages.push(row),
                _ => {}
            }
        }
        facts
    }
}

fn title(name: &str) -> Markup {
    html! {
        div.title {
            span.close aria-hidden="true" {}
            h2 { (name) }
        }
    }
}

fn value(text: &str) -> Markup {
    html! {
        @if text.is_empty() { i { "none" } } @else { (text) }
    }
}

pub(super) fn render(data: &[u8], suffix: Option<&str>) -> String {
    let facts = Facts::read(data);
    let cluster = facts.cluster.as_ref();
    let name = cluster.map_or("aither", |row| &row[1]);
    let count = facts.machines.len();
    html! {
        (DOCTYPE)
        html lang="en" {
            head {
                meta charset="utf-8";
                meta name="viewport" content="width=device-width, initial-scale=1";
                title { (name) " - aither" }
                style { (PreEscaped(include_str!("console.css"))) }
            }
            body {
                header.menubar {
                    span.logo {
                        svg viewBox="0 0 16 16" aria-hidden="true" {
                            path d="M3 1h11v14H3z" {}
                            path fill="#fff" d="M5 2h8v12H5z" {}
                            path d="M1 3h4v1H1zM1 6h4v1H1zM1 9h4v1H1zM1 12h4v1H1zM7 5h5v1H7zM7 8h5v1H7zM7 11h3v1H7z" {}
                        }
                        "aither"
                    }
                    span #state {
                        (name) " - " (count) " machine" @if count != 1 { "s" }
                    }
                }
                main.desk {
                    section.window.wide {
                        (title("Iris, end to end"))
                        div.pane {
                            ol.flow {
                                li { b { "Data" } "Read iris.csv into an Arrow table." }
                                li { b { "Train" } "Fit a softmax classifier." }
                                li { b { "Record" } "Save the run, metrics and model." }
                                li { b { "Serve" } "Predict over HTTP with aither serve." }
                            }
                            p { "Open " code { "iris.py" } " in the notebook. On a laptop, run "
                                code { "aither notebook examples/iris.py" } "." }
                        }
                    }
                    section.window {
                        (title("Open"))
                        div.pane {
                            @if let Some(suffix) = suffix {
                                @if facts.links.is_empty() {
                                    p { i { "The installer wrote no local links." } }
                                } @else {
                                    ul.links {
                                        @for row in &facts.links {
                                            li {
                                                a.button href={ (&row[2]) (suffix) } { (&row[1]) }
                                                " " (&row[3])
                                            }
                                        }
                                    }
                                }
                            } @else {
                                p { "The notebook runs code, so it needs the cluster token." }
                                form.token action="/" method="get" {
                                    input type="password" name="token" placeholder="token" autocomplete="off" aria-label="token" required;
                                    button { "Open" }
                                }
                            }
                        }
                    }
                    section.window {
                        (title("Cluster"))
                        div.pane {
                            table.facts {
                                tr { th { "Name" } td { (value(name)) } }
                                @for (index, label) in [(2, "Backend"), (3, "Image"), (4, "Deployed")] {
                                    tr {
                                        th { (label) }
                                        td { (value(cluster.map_or("", |row| &row[index]))) }
                                    }
                                }
                            }
                        }
                    }
                    section.window.wide {
                        (title("Machines"))
                        div.pane {
                            @if facts.machines.is_empty() {
                                p { i { "The installer wrote no machines." } }
                            } @else {
                                table.list {
                                    tr { th { "Machine" } th { "VM" } th { "Roles" } th { "Tailnet" } }
                                    @for row in &facts.machines {
                                        tr {
                                            td { (&row[1]) }
                                            td { code { (&row[2]) } }
                                            td { (&row[3]) }
                                            td {
                                                @if suffix.is_some() { code { (value(&row[4])) } }
                                                @else { i { "with the token" } }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    section.window.wide {
                        (title("Packages"))
                        div.pane {
                            table.list {
                                tr { th { "Package" } th { "Version" } }
                                @for row in &facts.packages {
                                    tr { td { code { (&row[1]) } } td { (&row[2]) } }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    .into_string()
}
