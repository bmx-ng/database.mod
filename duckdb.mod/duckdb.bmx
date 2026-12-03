SuperStrict

Rem
bbdoc: DuckDB driver for Database.Core.
about: Extract the DuckDB C client for your target into this module's duckdb directory
before building. See README.md for setup and an example.
End Rem
Module Database.DuckDB

ModuleInfo "Version: 1.00"
ModuleInfo "Modserver: BRL"

ModuleInfo "LD_OPTS: -L%PWD%/duckdb"
?MacOS
	ModuleInfo "LD_OPTS: -Wl,-rpath,@loader_path"
	Import "-lduckdb"
?Linux
	ModuleInfo "LD_OPTS: -Wl,-rpath,'$ORIGIN'"
	Import "-lduckdb"
?Win32
	Import "-l:duckdb.dll"
?

Import Database.Core
Import "glue.c"

Rem
bbdoc: A connection to a DuckDB database file or an in-memory database.
End Rem
Type TDBDuckDB Extends TDBConnection

	Private
	Field database:Byte Ptr
	Field nativeMessage:String

	Public
	Field _queryHandles:TList = New TList
	Function Create:TDBConnection(dbname:String = Null, host:String = Null, ..
		port:Int = Null, user:String = Null, password:String = Null, ..
		server:String = Null, options:String = Null)
		Local connection:TDBDuckDB = New TDBDuckDB
		connection.Init(dbname, host, port, user, password, server, options)
		connection.open()
		Return connection
	End Function

	Method open:Int(user:String = Null, pass:String = Null) Override
		resetError()
		If _isOpen Then
			Return True
		End If

		If _dbname.Find(Chr(0)) >= 0 Then
			setError("DuckDB path contains a null character", Null, TDatabaseError.ERROR_CONNECTION)
			Return False
		End If

		Local path:Byte Ptr
		If _dbname Then
			path = _dbname.ToUTF8String()
		End If

		Local message:Byte Ptr
		Local status:Int = duckdb_open_ext(path, Varptr database, Null, Varptr message)
		If path Then
			MemFree(path)
		End If

		If status <> 0 Then
			setError("Error opening DuckDB database", String.FromUTF8String(message), TDatabaseError.ERROR_CONNECTION)
			If message Then
				duckdb_free(message)
			End If

			close()
			Return False
		End If

		If duckdb_connect(database, Varptr handle) <> 0 Then
			setError("Error connecting to DuckDB database", Null, TDatabaseError.ERROR_CONNECTION)
			close()
			Return False
		End If

		_isOpen = True
		Return True
	End Method

	Method close() Override
		For Local resources:TDuckDBQueryHandles = EachIn _queryHandles
			resources.release()
			resources.link = Null
		Next

		_queryHandles.Clear()

		If handle Then
			duckdb_disconnect(Varptr handle)
		End If

		If database Then
			duckdb_close(Varptr database)
		End If

		_isOpen = False
	End Method

	Method free() Override
		close()
		Super.free()
	End Method

	Method databaseHandle:Byte Ptr() Override
		Return handle
	End Method

	Method createResultSet:TQueryResultSet() Override
		Return TDuckDBResultSet.Create(Self)
	End Method

	Method setError(message:String, append:String = Null, eType:Int, errorValue:Int = 0) Override
		nativeMessage = append
		Super.setError(message, append, eType, errorValue)
	End Method

	Method nativeErrorMessage:String(err:Int) Override
		If hasError() Then
			Return nativeMessage
		End If

		Return ""
	End Method

	Method hasPrepareSupport:Int() Override
		Return True
	End Method

	Method hasTransactionSupport:Int() Override
		Return True
	End Method

	Method startTransaction:Int() Override
		Return transaction("BEGIN TRANSACTION")
	End Method

	Method commit:Int() Override
		Return transaction("COMMIT")
	End Method

	Method rollback:Int() Override
		Return transaction("ROLLBACK")
	End Method

	Method getTables:String[]() Override
		Local names:TList = New TList
		Local q:TDatabaseQuery = executeQuery("SELECT table_name FROM duckdb_tables() " + ..
			"WHERE database_name = current_database() AND schema_name = current_schema() ORDER BY table_name")
		While q.nextRow()
			names.AddLast(q.value(0).getString())
		Wend

		q.free()

		Local tables:String[] = New String[names.Count()]
		Local i:Int
		For Local name:String = EachIn names
			tables[i] = name
			i :+ 1
		Next

		Return tables
	End Method

	Method tableExists:Int(tableName:String) Override
		Local q:TDatabaseQuery = TDatabaseQuery.Create(Self)
		Local exists:Int
		If q.prepare("SELECT 1 FROM duckdb_tables() WHERE database_name = current_database() " + ..
				"AND schema_name = current_schema() AND " + duckDBTableNameMatches) Then
			q.addString(tableName)
			exists = q.execute() And q.nextRow()
		End If

		q.free()
		Return exists
	End Method

	Method getTableInfo:TDBTable(tableName:String, withDDL:Int = False) Override
		Local q:TDatabaseQuery = TDatabaseQuery.Create(Self)
		Local table:TDBTable
		If q.prepare("SELECT t.table_name, t.sql, c.column_name, c.data_type, c.is_nullable, c.column_default " + ..
				"FROM duckdb_tables() t JOIN duckdb_columns() c USING (database_name, schema_name, table_name) " + ..
				"WHERE t.database_name = current_database() AND t.schema_name = current_schema() " + ..
				"AND " + duckDBTableNameMatches + " ORDER BY c.column_index") Then
			q.addString(tableName)
			If q.execute() And q.nextRow() Then
				table = New TDBTable
				table.name = q.value(0).getString()
				If withDDL And q.value(1) Then
					table.ddl = q.value(1).getString()
				End If

				Local columns:TList = New TList
				Repeat
					Local kind:Int = TDuckDBResultSet.dbTypeFromNative(q.value(3).getString())
					columns.AddLast(TDBColumn.Create(q.value(2).getString(), kind, q.value(4).getInt(), q.value(5)))
				Until Not q.nextRow()

				table.SetCountColumns(columns.Count())
				Local i:Int
				For Local column:TDBColumn = EachIn columns
					table.SetColumn(i, column)
					i :+ 1
				Next
			End If
		End If

		q.free()
		Return table
	End Method

	Private
	Method transaction:Int(sql:String)
		Local q:TDatabaseQuery = executeQuery(sql)
		q.free()
		If hasError() Then
			If _isOpen Then
				error().errorType = TDatabaseError.ERROR_TRANSACTION
			End If

			Return False
		End If

		Return True
	End Method

End Type

Private

' DuckDB folds ASCII letters for identifier comparisons.
Const duckDBTableNameMatches:String = ..
	"translate(table_name, 'ABCDEFGHIJKLMNOPQRSTUVWXYZ', 'abcdefghijklmnopqrstuvwxyz') = " + ..
	"translate(?, 'ABCDEFGHIJKLMNOPQRSTUVWXYZ', 'abcdefghijklmnopqrstuvwxyz')"

' The connection tracks native resources without retaining the BlitzMax query objects.
Type TDuckDBQueryHandles
	Field link:TLink
	Field statement:Byte Ptr
	Field result:Byte Ptr
	Field chunk:Byte Ptr

	Method releaseChunk()
		If chunk Then
			duckdb_destroy_data_chunk(Varptr chunk)
		End If
	End Method

	Method releaseResult()
		releaseChunk()
		If result Then
			bmx_duckdb_destroy_result(result)
			result = Null
		End If
	End Method

	Method release()
		releaseResult()
		If statement Then
			duckdb_destroy_prepare(Varptr statement)
		End If
	End Method
End Type

Type TDuckDBResultSet Extends TQueryResultSet
	Field resources:TDuckDBQueryHandles = New TDuckDBQueryHandles
	Field changedRows:Int = -1
	Field chunkSize:ULong
	Field chunkRow:ULong

	Function Create:TQueryResultSet(db:TDBConnection, sql:String = Null)
		Local result:TDuckDBResultSet = New TDuckDBResultSet
		result.Init(db, sql)
		result.rec = TQueryRecord.Create()
		Return result
	End Function

	Method clear() Override
		clearBindValues()
		resources.release()
		If resources.link Then
			resources.link.Remove()
			resources.link = Null
		End If

		values = Null
		rec = TQueryRecord.Create()
		index = SQL_BeforeFirstRow
		_isActive = False
		changedRows = -1
	End Method

	' DuckDB copies bound values. Dropping our references leaves caller-owned values intact.
	Method clearBindValues() Override
		boundValues = Null
		bindCount = 0
	End Method

	Method bindValue(position:Int, value:TDBType) Override
		If boundValues.length <= position Then
			boundValues = boundValues[..position + 1]
		End If

		boundValues[position] = value
		bindCount = Max(bindCount, position + 1)
	End Method

	Method reset() Override
		resources.releaseResult()
	End Method

	Method isActive:Int() Override
		Return _isActive And resources.link <> Null
	End Method

	Method dataValue:TDBType(column:Int) Override
		If isValid() Then
			Return Super.dataValue(column)
		End If

		Return Null
	End Method

	Method executeQuery:Int(statement:String) Override
		If statement.Find(Chr(0)) >= 0 Then
			conn.setError("DuckDB SQL contains a null character", Null, TDatabaseError.ERROR_STATEMENT)
			Return False
		End If

		If Not allocateResult() Then
			Return False
		End If

		resources.link = TDBDuckDB(conn)._queryHandles.AddLast(resources)
		Local sql:Byte Ptr = statement.ToUTF8String()
		Local status:Int = duckdb_query(conn.handle, sql, resources.result)
		MemFree(sql)
		Return finishExecution(status)
	End Method

	Method prepare:Int(statement:String) Override
		If statement.Find(Chr(0)) >= 0 Then
			conn.setError("DuckDB SQL contains a null character", Null, TDatabaseError.ERROR_STATEMENT)
			Return False
		End If

		Local sql:Byte Ptr = statement.ToUTF8String()
		Local prepared:Byte Ptr
		Local status:Int = duckdb_prepare(conn.handle, sql, Varptr prepared)
		resources.statement = prepared
		MemFree(sql)
		If status <> 0 Then
			conn.setError("Error preparing DuckDB statement", String.FromUTF8String(duckdb_prepare_error(resources.statement)), ..
				TDatabaseError.ERROR_STATEMENT)
			resources.release()
			Return False
		End If

		resources.link = TDBDuckDB(conn)._queryHandles.AddLast(resources)
		Return True
	End Method

	Method execute:Int() Override
		resources.releaseResult()
		rec = TQueryRecord.Create()
		values = Null
		index = SQL_BeforeFirstRow
		_isActive = False
		changedRows = -1

		If Not resources.statement Then
			conn.setError("No DuckDB statement is prepared on this connection", Null, TDatabaseError.ERROR_STATEMENT)
			Return False
		End If

		If ULong(bindCount) <> duckdb_nparams(resources.statement) Then
			conn.setError("DuckDB parameter count mismatch", Null, TDatabaseError.ERROR_STATEMENT)
			Return False
		End If

		If duckdb_clear_bindings(resources.statement) <> 0 Then
			conn.setError("Error clearing DuckDB bindings", Null, TDatabaseError.ERROR_STATEMENT)
			Return False
		End If

		For Local i:Int = 0 Until bindCount
			If bindParameter(ULong(i) + 1, boundValues[i]) <> 0 Then
				conn.setError("Error binding DuckDB parameter " + (i + 1), Null, TDatabaseError.ERROR_STATEMENT)
				Return False
			End If
		Next

		If Not allocateResult() Then
			Return False
		End If

		Return finishExecution(duckdb_execute_prepared(resources.statement, resources.result))
	End Method

	Method bindParameter:Int(position:ULong, value:TDBType)
		Local statement:Byte Ptr = resources.statement
		If Not value Or value.isNull() Then
			Return duckdb_bind_null(statement, position)
		End If

		Select value.kind()
			Case DBTYPE_BOOL
				Return duckdb_bind_boolean(statement, position, Byte(value.getInt() <> 0))
			Case DBTYPE_BYTE, DBTYPE_SHORT, DBTYPE_INT
				Return duckdb_bind_int32(statement, position, value.getInt())
			Case DBTYPE_LONG
				Return duckdb_bind_int64(statement, position, value.getLong())
			Case DBTYPE_UINT
				Return duckdb_bind_uint32(statement, position, value.getUInt())
			Case DBTYPE_ULONG
				Return duckdb_bind_uint64(statement, position, value.getULong())
			Case DBTYPE_FLOAT
				Return duckdb_bind_float(statement, position, value.getFloat())
			Case DBTYPE_DOUBLE
				Return duckdb_bind_double(statement, position, value.getDouble())
			Case DBTYPE_BLOB
				Return duckdb_bind_blob(statement, position, value.getBlob(), ULong(value.size()))
			Case DBTYPE_DECIMAL
				Return bmx_duckdb_bind_text(statement, position, value.getDecimal().ToString())
			Case DBTYPE_STRING, DBTYPE_DATE, DBTYPE_TIME, DBTYPE_DATETIME
				Return bmx_duckdb_bind_text(statement, position, value.getString())
		End Select

		Return 1
	End Method

	Method allocateResult:Int()
		resources.result = bmx_duckdb_create_result()
		If resources.result Then
			Return True
		End If

		conn.setError("Unable to allocate DuckDB result", Null, TDatabaseError.ERROR_STATEMENT)
		Return False
	End Method

	Method finishExecution:Int(status:Int)
		Local result:Byte Ptr = resources.result
		If status <> 0 Then
			conn.setError("Error executing DuckDB statement", String.FromUTF8String(duckdb_result_error(result)), ..
				TDatabaseError.ERROR_STATEMENT, duckdb_result_error_type(result))
			reset()
			Return False
		End If

		changedRows = Int(Min(duckdb_rows_changed(result), ULong($7fffffff)))
		_isActive = True
		If Not bmx_duckdb_has_rows(result) Then
			rec.setIsEmptySet()
			reset()
			Return True
		End If

		Local count:Int = Int(duckdb_column_count(result))
		rec.init(count)
		values = New TDBType[count]
		For Local i:Int = 0 Until count
			Local column:ULong = ULong(i)
			Local nativeType:Int = duckdb_column_type(result, column)
			Local field:TQueryField = TQueryField.Create(String.FromUTF8String(duckdb_column_name(result, column)), ..
				dbTypeFromNative("", nativeType))
			field.dtype = nativeType
			If nativeType = DUCKDB_TYPE_DECIMAL Then
				Local width:Int, scale:Int, storage:Int
				bmx_duckdb_decimal_details(result, column, Varptr width, Varptr scale, Varptr storage)
				field.length = width
				field.precision = scale
				field.dflags = storage
			End If

			rec.setField(i, field)
		Next

		If Not fetchChunk() Then
			rec.setIsEmptySet()
			reset()
		End If

		Return True
	End Method

	Method fetchChunk:Int()
		resources.releaseChunk()
		resources.chunk = bmx_duckdb_fetch_chunk(resources.result)
		chunkRow = 0
		chunkSize = 0
		If resources.chunk Then
			chunkSize = duckdb_data_chunk_get_size(resources.chunk)
		End If

		Return chunkSize > 0
	End Method

	Method firstRow:Int() Override
		If nextRow() Then
			Return True
		End If

		index = SQL_AfterLastRow
		reset()
		Return False
	End Method

	Method nextRow:Int() Override
		If Not isActive() Or Not resources.chunk Then
			Return False
		End If

		If chunkRow = chunkSize And Not fetchChunk() Then
			Return False
		End If

		For Local i:Int = 0 Until values.length
			Local field:TQueryField = rec.getField(i)
			Local vector:Byte Ptr = duckdb_data_chunk_get_vector(resources.chunk, ULong(i))
			Local value:TDBType
			If Not bmx_duckdb_is_null(vector, chunkRow) Then
				value = readValue(field, duckdb_vector_get_data(vector), chunkRow)
				If Not value Then
					conn.setError("Cannot read DuckDB column " + field.name + " (type " + field.dtype + ..
						"). Cast it to VARCHAR or another supported type.", Null, TDatabaseError.ERROR_STATEMENT)
					Return False
				End If
			End If

			values[i] = value
			field.value = value
		Next

		chunkRow :+ 1
		index :+ 1
		Return True
	End Method

	Method readValue:TDBType(field:TQueryField, data:Byte Ptr, row:ULong)
		Select field.dtype
			Case DUCKDB_TYPE_BOOLEAN
				Return TDBBool.Set(bmx_duckdb_read_int(data, row, field.dtype))
			Case DUCKDB_TYPE_TINYINT, DUCKDB_TYPE_SMALLINT, DUCKDB_TYPE_INTEGER, DUCKDB_TYPE_UTINYINT, DUCKDB_TYPE_USMALLINT
				Return TDBInt.Set(bmx_duckdb_read_int(data, row, field.dtype))
			Case DUCKDB_TYPE_BIGINT
				Return TDBLong.Set((Long Ptr(data))[row])
			Case DUCKDB_TYPE_UINTEGER
				Return TDBUInt.Set((UInt Ptr(data))[row])
			Case DUCKDB_TYPE_UBIGINT
				Return TDBULong.Set((ULong Ptr(data))[row])
			Case DUCKDB_TYPE_FLOAT
				Return TDBFloat.Set((Float Ptr(data))[row])
			Case DUCKDB_TYPE_DOUBLE
				Return TDBDouble.Set((Double Ptr(data))[row])
			Case DUCKDB_TYPE_VARCHAR, DUCKDB_TYPE_BLOB
				Local length:UInt
				Local bytes:Byte Ptr = bmx_duckdb_read_bytes(data, row, Varptr length)
				If length > UInt($7fffffff) Then
					Return Null
				End If

				If field.dtype = DUCKDB_TYPE_VARCHAR Then
					Return TDBString.Set(String.FromUTF8Bytes(bytes, Int(length)))
				End If

				If length = 0 Then
					bytes = Null
				End If

				Return TDBBlob.Set(bytes, Int(length))
			Default
				Local text:Byte Ptr = bmx_duckdb_read_text(data, row, field.dtype, field.length, field.precision, field.dflags)
				If Not text Then
					Return Null
				End If

				Local value:String = String.FromUTF8String(text)
				duckdb_free(text)
				If field.dtype = DUCKDB_TYPE_DECIMAL Then
					Local number:TDBDecimal = New TDBDecimal
					number.setString(value)
					Return number
				End If

				Return TDBString.Set(value)
		End Select
	End Method

	Function dbTypeFromNative:Int(name:String, nativeType:Int = 0, flags:Int = 0)
		Select nativeType
			Case DUCKDB_TYPE_BOOLEAN
				Return DBTYPE_BOOL
			Case DUCKDB_TYPE_TINYINT, DUCKDB_TYPE_SMALLINT, DUCKDB_TYPE_INTEGER, ..
					DUCKDB_TYPE_UTINYINT, DUCKDB_TYPE_USMALLINT
				Return DBTYPE_INT
			Case DUCKDB_TYPE_BIGINT
				Return DBTYPE_LONG
			Case DUCKDB_TYPE_UINTEGER
				Return DBTYPE_UINT
			Case DUCKDB_TYPE_UBIGINT
				Return DBTYPE_ULONG
			Case DUCKDB_TYPE_FLOAT
				Return DBTYPE_FLOAT
			Case DUCKDB_TYPE_DOUBLE
				Return DBTYPE_DOUBLE
			Case DUCKDB_TYPE_BLOB
				Return DBTYPE_BLOB
			Case DUCKDB_TYPE_DECIMAL
				Return DBTYPE_DECIMAL
		End Select

		Select name
			Case "BOOLEAN"
				Return DBTYPE_BOOL
			Case "TINYINT", "SMALLINT", "INTEGER", "UTINYINT", "USMALLINT"
				Return DBTYPE_INT
			Case "BIGINT"
				Return DBTYPE_LONG
			Case "UINTEGER"
				Return DBTYPE_UINT
			Case "UBIGINT"
				Return DBTYPE_ULONG
			Case "FLOAT"
				Return DBTYPE_FLOAT
			Case "DOUBLE"
				Return DBTYPE_DOUBLE
			Case "BLOB"
				Return DBTYPE_BLOB
			Case "DECIMAL"
				Return DBTYPE_DECIMAL
		End Select

		If name.StartsWith("DECIMAL(") And name.EndsWith(")") Then
			Return DBTYPE_DECIMAL
		End If

		Return DBTYPE_STRING
	End Function

	Method rowsAffected:Int() Override
		If isActive() Then
			Return changedRows
		End If

		Return -1
	End Method

	Method lastInsertedId:Long() Override
		Return 0
	End Method
End Type

Const DUCKDB_TYPE_BOOLEAN:Int = 1
Const DUCKDB_TYPE_TINYINT:Int = 2
Const DUCKDB_TYPE_SMALLINT:Int = 3
Const DUCKDB_TYPE_INTEGER:Int = 4
Const DUCKDB_TYPE_BIGINT:Int = 5
Const DUCKDB_TYPE_UTINYINT:Int = 6
Const DUCKDB_TYPE_USMALLINT:Int = 7
Const DUCKDB_TYPE_UINTEGER:Int = 8
Const DUCKDB_TYPE_UBIGINT:Int = 9
Const DUCKDB_TYPE_FLOAT:Int = 10
Const DUCKDB_TYPE_DOUBLE:Int = 11
Const DUCKDB_TYPE_VARCHAR:Int = 17
Const DUCKDB_TYPE_BLOB:Int = 18
Const DUCKDB_TYPE_DECIMAL:Int = 19

Extern
	Function duckdb_open_ext:Int(path:Byte Ptr, database:Byte Ptr Ptr, config:Byte Ptr, message:Byte Ptr Ptr)

	Function duckdb_close(database:Byte Ptr Ptr)

	Function duckdb_connect:Int(database:Byte Ptr, connection:Byte Ptr Ptr)

	Function duckdb_disconnect(connection:Byte Ptr Ptr)

	Function duckdb_free(memory:Byte Ptr)

	Function duckdb_query:Int(connection:Byte Ptr, statement:Byte Ptr, result:Byte Ptr)

	Function duckdb_prepare:Int(connection:Byte Ptr, statement:Byte Ptr, prepared:Byte Ptr Ptr)

	Function duckdb_prepare_error:Byte Ptr(prepared:Byte Ptr)

	Function duckdb_destroy_prepare(prepared:Byte Ptr Ptr)

	Function duckdb_execute_prepared:Int(prepared:Byte Ptr, result:Byte Ptr)

	Function duckdb_nparams:ULong(prepared:Byte Ptr)

	Function duckdb_clear_bindings:Int(prepared:Byte Ptr)

	Function duckdb_bind_null:Int(prepared:Byte Ptr, index:ULong)

	Function duckdb_bind_boolean:Int(prepared:Byte Ptr, index:ULong, value:Byte)

	Function duckdb_bind_int32:Int(prepared:Byte Ptr, index:ULong, value:Int)

	Function duckdb_bind_int64:Int(prepared:Byte Ptr, index:ULong, value:Long)

	Function duckdb_bind_uint32:Int(prepared:Byte Ptr, index:ULong, value:UInt)

	Function duckdb_bind_uint64:Int(prepared:Byte Ptr, index:ULong, value:ULong)

	Function duckdb_bind_float:Int(prepared:Byte Ptr, index:ULong, value:Float)

	Function duckdb_bind_double:Int(prepared:Byte Ptr, index:ULong, value:Double)

	Function duckdb_bind_blob:Int(prepared:Byte Ptr, index:ULong, value:Byte Ptr, length:ULong)

	Function duckdb_result_error:Byte Ptr(result:Byte Ptr)

	Function duckdb_result_error_type:Int(result:Byte Ptr)

	Function duckdb_column_count:ULong(result:Byte Ptr)

	Function duckdb_column_name:Byte Ptr(result:Byte Ptr, column:ULong)

	Function duckdb_column_type:Int(result:Byte Ptr, column:ULong)

	Function duckdb_rows_changed:ULong(result:Byte Ptr)

	Function duckdb_destroy_data_chunk(chunk:Byte Ptr Ptr)

	Function duckdb_data_chunk_get_size:ULong(chunk:Byte Ptr)

	Function duckdb_data_chunk_get_vector:Byte Ptr(chunk:Byte Ptr, column:ULong)

	Function duckdb_vector_get_data:Byte Ptr(vector:Byte Ptr)

	Function bmx_duckdb_create_result:Byte Ptr()

	Function bmx_duckdb_destroy_result(result:Byte Ptr)

	Function bmx_duckdb_fetch_chunk:Byte Ptr(result:Byte Ptr)

	Function bmx_duckdb_has_rows:Int(result:Byte Ptr)

	Function bmx_duckdb_bind_text:Int(prepared:Byte Ptr, index:ULong, value:String)

	Function bmx_duckdb_is_null:Int(vector:Byte Ptr, row:ULong)

	Function bmx_duckdb_read_int:Int(data:Byte Ptr, row:ULong, nativeType:Int)

	Function bmx_duckdb_read_bytes:Byte Ptr(data:Byte Ptr, row:ULong, length:UInt Ptr)

	Function bmx_duckdb_decimal_details(result:Byte Ptr, column:ULong, width:Int Ptr, scale:Int Ptr, storage:Int Ptr)

	Function bmx_duckdb_read_text:Byte Ptr(data:Byte Ptr, row:ULong, nativeType:Int, width:Int, scale:Int, storage:Int)
End Extern

Type TDuckDBDatabaseLoader Extends TDatabaseLoader
	Method New()
		_type = "DUCKDB"
	End Method

	Method LoadDatabase:TDBConnection(dbname:String = Null, host:String = Null, port:Int = Null, ..
		user:String = Null, password:String = Null, server:String = Null, options:String = Null) Override
		Return TDBDuckDB.Create(dbname, host, port, user, password, server, options)
	End Method
End Type

AddDatabaseLoader(New TDuckDBDatabaseLoader)
