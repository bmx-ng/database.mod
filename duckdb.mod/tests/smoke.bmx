SuperStrict
Framework Database.DuckDB
Import BRL.StandardIO
Import BRL.FileSystem

If AppArgs.length <> 2 Then Throw "Pass a path for a new test database"
Local path:String = AppArgs[1]
If FileType(path) <> 0 Then Throw "Test database path already exists"
Global db:TDBConnection = LoadDatabase("DUCKDB", path)
Check(db <> Null And db.isOpen(), "open")
Local q:TDatabaseQuery = db.executeQuery("CREATE TABLE ~qCafé's~q (id BIGINT PRIMARY KEY, label VARCHAR, payload BLOB, amount DECIMAL(38,8) DEFAULT 0)")
Check(Not db.hasError(), "create")
Check(Not q.nextRow(), "create rows")
q.free()
Check(db.tableExists("CAFé'S"), "table exists")
Check(db.getTables().length = 1, "list tables")
Local tbl:TDBTable = db.getTableInfo("Café's", True)
Check(tbl <> Null And tbl.columns.length = 4 And tbl.ddl.StartsWith("CREATE"), "table info")
Check(tbl.columns[0].nullable = False And tbl.columns[1].nullable, "table nullability")
Check(tbl.columns[3].dbType = DBTYPE_DECIMAL And tbl.columns[3].defaultValue, "table decimal metadata")

Check(db.startTransaction(), "begin")
q = TDatabaseQuery.Create(db)
Check(q.prepare("INSERT INTO ~qCafé's~q VALUES (?, ?, ?, ?)"), "prepare")
q.addLong(1)
q.addString("text 😀" + Chr(0) + "tail")
Local bytes:Byte[] = [Byte(0), Byte(255), Byte(1)]
q.addBindValue(TDBBlob.Set(Varptr bytes[0], 3))
q.addString("-123456789012345678901234567890.12345678")
Check(q.execute() And q.rowsAffected() = 1, "insert and affected rows")
Check(Not q.nextRow(), "insert rows")
q.clearBindValues()
q.addLong(2)
q.addNull()
q.addBindValue(TDBBlob.Set(Null, 0))
q.addString("-1.00")
Check(q.execute(), "reuse prepared with null and empty blob")
Check(db.commit(), "commit")
Check(db.startTransaction(), "second begin")
q.setLong(0, 3)
Check(q.execute(), "insert rollback")
Check(db.rollback(), "rollback")

Local rows:TDatabaseQuery = db.executeQuery("SELECT * FROM ~qCafé's~q ORDER BY id")
Check(rows.rowRecord().count() = 4, "metadata before first row")
Check(rows.nextRow(), "first row")
Check(rows.value(0).getLong() = 1, "first id")
Check(rows.value(1).getString() = "text 😀" + Chr(0) + "tail", "UTF-8 and NUL")
Check(rows.value(2).size() = 3 And rows.value(2).getBlob()[1] = 255, "blob")
Check(rows.value(3).getDecimal().ToString() = "-123456789012345678901234567890.12345678", "decimal")
Check(rows.nextRow(), "second row")
Check(rows.value(1) = Null And rows.rowRecord().value(1) = Null, "null resets record")
Check(rows.value(2) <> Null And rows.value(2).size() = 0 And Not rows.value(2).isNull(), "empty blob")
Check(Not rows.nextRow() And Not rows.nextRow(), "row exhaustion and rollback")
rows.free()

rows = db.executeQuery("SELECT i FROM range(5000) t(i)")
Local i:Int
For Local record:TQueryRecord = EachIn rows
	If record.getLong(0) <> i Then Throw "Incorrect value at chunk row " + i
	i :+ 1
Next
Check(i = 5000, "chunk count")
rows.free()

rows = db.executeQuery("SELECT 3 AS value WHERE FALSE")
Check(rows.rowRecord().count() = 1 And Not rows.nextRow() And Not rows.nextRow(), "empty result metadata")
rows.free()

rows = db.executeQuery("SELECT true, -5::TINYINT, -123::SMALLINT, 4294967295::UINTEGER, 18446744073709551615::UBIGINT, ''::VARCHAR, DATE '2024-02-29', 1.25::FLOAT")
Check(rows.nextRow(), "scalar row")
Check(rows.value(0).getInt() = 1 And rows.value(1).getInt() = -5 And rows.value(2).getInt() = -123, "bool and signed values")
Check(rows.value(3).getUInt() = $ffffffff And rows.value(4).getULong() = $ffffffffffffffff, "unsigned values")
Check(rows.value(5) <> Null And Not rows.value(5).isNull() And rows.value(5).getString() = "", "empty string")
Check(rows.value(6).getString() = "2024-02-29" And rows.value(7).getFloat() = 1.25, "date and float")

db.close()
Check(Not rows.isActive() And Not rows.nextRow(), "close invalidates result")
Check(db.open(), "reopen")
Check(Not q.execute() And db.hasError(), "close invalidates statement")
Check(q.execute("SELECT count(*) FROM ~qCafé's~q") And q.nextRow() And q.value(0).getLong() = 2, "persisted rows")
Check(Not db.hasError(), "successful query clears error")
Check(Not q.execute("splat") And db.hasError(), "invalid SQL")
Check(q.prepare("SELECT ?::INTEGER"), "prepare again")
Check(Not q.execute() And db.hasError(), "parameter count")
q.addInt(42)
Check(q.execute() And q.nextRow() And q.value(0).getInt() = 42, "recover from binding error")
Check(q.prepare("SELECT ?::DECIMAL(10,2)"), "prepare decimal")
Local decimalValue:TDBDecimal = New TDBDecimal
decimalValue.setString("-12.34")
q.addBindValue(decimalValue)
Check(q.execute() And q.nextRow() And q.value(0).getDecimal().ToString() = "-12.34", "decimal binding")
q.clearBindValues()
Check(decimalValue.getDecimal().ToString() = "-12.34", "clear preserves caller-owned decimal")
rows.free()
q.free()
db.close()
DeleteFile(path)

db = LoadDatabase("DUCKDB")
Check(db.isOpen(), "in-memory default")
q = db.executeQuery("SELECT [1, 2]")
Check(Not q.nextRow() And db.hasError(), "unsupported result type")
q.free()
db.close()

db = LoadDatabase("DUCKDB", path + "/cannot-open.duckdb")
Check(Not db.isOpen() And db.hasError() And db.error().nativeError(), "open failure details")
db.close()
Print "DuckDB smoke test passed"

Function Check(condition:Int, message:String)
	If Not condition Then
		If db And db.hasError() Then message :+ " - " + db.error().toString()
		Throw message
	End If
End Function
