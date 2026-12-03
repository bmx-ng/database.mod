# Database.DuckDB

`Database.DuckDB` implements the `Database.Core` connection and query interfaces for embedded DuckDB databases.

## Set up the client

1. Download the [DuckDB C client](https://duckdb.org/docs/stable/clients/c/overview) for your target OS and architecture. The macOS build was verified with DuckDB 2.0.1.
2. Extract `duckdb.h` and the shared library directly into `BlitzMax-bcc2/mod/database.mod/duckdb.mod/duckdb/`. Use the header and library from the same package.
3. Build your application with `Import Database.DuckDB`. Place the shared library beside the executable at runtime. For a macOS app bundle, place it in `Contents/MacOS/` beside the executable.

| Target | Shared library |
| --- | --- |
| macOS | `libduckdb.dylib` |
| Linux | `libduckdb.so` |
| Windows (MinGW) | `duckdb.dll` |

## Create, write, and query a database

```blitzmax
SuperStrict

Import Database.DuckDB

Local db:TDBConnection = LoadDatabase("DUCKDB", "example.duckdb")
If Not db.isOpen() Then Throw db.error().toString()

Local q:TDatabaseQuery = db.executeQuery("CREATE TABLE IF NOT EXISTS messages (message VARCHAR)")
If db.hasError() Then Throw db.error().toString()

If Not q.prepare("INSERT INTO messages VALUES (?)") Then Throw db.error().toString()
q.addString("Hello from BlitzMax")
If Not q.execute() Then Throw db.error().toString()

If Not q.execute("SELECT message FROM messages") Then Throw db.error().toString()
While q.nextRow()
	Print q.value(0).getString()
Wend
If db.hasError() Then Throw db.error().toString()

q.free()
db.close()
```

Omit the filename or pass `:memory:` to open an in-memory database. The connection supports transactions and table metadata for the current database and schema. Prepared parameter positions in `TDatabaseQuery` are zero-based.

Results support SQL NULL, Boolean, integer, floating-point, text, BLOB, and DECIMAL values. DATE, TIME, common TIMESTAMP variants, and 128-bit integers are returned as strings. For other types such as LIST or STRUCT, cast the selected column to `VARCHAR` or another supported type in SQL. Use `INSERT ... RETURNING` to retrieve generated IDs.

The smoke test at `tests/smoke.bmx` takes a path to a new temporary database file and removes it after the test passes.
