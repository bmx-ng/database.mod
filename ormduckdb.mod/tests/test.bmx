SuperStrict

Framework BRL.StandardIO
Import BRL.MaxUnit
Import Database.OrmDuckDB

New TTestSuite.Run()

Type TOrmDuckDBTest Extends TTest

	Method Test_ExplicitKeyCrud() { test }
		Local orm:TOrm = TOrm.Create("DUCKDB", ":memory:")
		Local items:TOrmDaoBase = ModelDao(orm, "TDuckDBOrmItem")
		orm.CreateTable("TDuckDBOrmItem")
		AssertTrue(orm.ValidateOnStartup().IsValid())

		Local item:TDuckDBOrmItem = New TDuckDBOrmItem
		item.code = "SKU-1"
		item.quantity = 4
		items.SaveObject(item)

		Local found:TDuckDBOrmItem = TDuckDBOrmItem(items.FindByIdObject(item.code))
		AssertNotNull(found)
		AssertEquals(4, found.quantity)

		found.quantity = 8
		items.UpdateObject(found)
		AssertTrue(items.ExistsWhere("quantity > ?", Params().AddInt(5)))
		AssertEquals(1, items.RemoveWhere("code = ?", Params().AddString(item.code)))
		AssertNull(items.FindByIdObject(item.code))
		orm.db.Close()
	End Method

	Method Test_GeneratedKeysWithQuotedNamesAndDefaultValues() { test }
		Local orm:TOrm = TOrm.Create("DUCKDB")
		Local entries:TOrmDaoBase = ModelDao(orm, "TDuckDBOrmKeyOnly")
		entries.model.tableName = "order.items'2026"
		entries.model.primaryKey.columnName = "entry_key"
		orm.CreateTable("TDuckDBOrmKeyOnly")

		Local first:TDuckDBOrmKeyOnly = New TDuckDBOrmKeyOnly
		entries.SaveObject(first)
		AssertEquals(1:Long, first.id)
		AssertNotNull(entries.FindByIdObject(first.id))

		orm.CreateTable("TDuckDBOrmKeyOnly")
		Local second:TDuckDBOrmKeyOnly = New TDuckDBOrmKeyOnly
		entries.SaveObject(second)
		AssertEquals(2:Long, second.id)
		AssertEquals(2:Long, entries.CountAll())
		orm.db.Close()
	End Method

	Method Test_ValuesAndTransactionRollback() { test }
		Local orm:TOrm = TOrm.Create("DUCKDB")
		Local entries:TOrmDaoBase = ModelDao(orm, "TDuckDBOrmEntry")
		orm.CreateTable("TDuckDBOrmEntry")

		Local item:TDuckDBOrmEntry = New TDuckDBOrmEntry
		item.enabled = True
		item.byteValue = 255
		item.shortValue = 65535
		item.unsignedInt = UInt(0) - 1
		item.unsignedLong = ULong(0) - 1
		item.amount = Decimal("123456789012345678901234567890.1234567890123")
		item.data = New TDuckDBOrmData
		item.data.label = "Café"

		Using Local tx:TOrmTransaction = orm.StartTransaction()
		Do
			entries.SaveObject(item)
			tx.Commit()
		End Using

		Local found:TDuckDBOrmEntry = TDuckDBOrmEntry(entries.FindByIdObject(item.id))
		AssertNotNull(found)
		AssertTrue(found.enabled)
		AssertEquals(item.byteValue, found.byteValue)
		AssertEquals(item.shortValue, found.shortValue)
		AssertEquals(item.unsignedInt, found.unsignedInt)
		AssertEquals(item.unsignedLong, found.unsignedLong)
		AssertEquals(item.amount.ToString(), found.amount.ToString())
		AssertNotNull(found.data)
		AssertEquals("Café", found.data.label)
		AssertTrue(entries.ExistsWhere("unsigned_long = ?", Params().AddULong(item.unsignedLong)))

		Using Local tx:TOrmTransaction = orm.StartTransaction(False)
		Do
			found.data = Null
			entries.UpdateObject(found)
			AssertNull(TDuckDBOrmEntry(entries.FindByIdObject(found.id)).data)
			AssertTrue(entries.ExistsWhere("data IS NULL"))
			tx.Rollback()
		End Using

		AssertNotNull(TDuckDBOrmEntry(entries.FindByIdObject(found.id)).data)
		AssertTrue(orm.ValidateOnStartup().IsValid())
		orm.db.Close()
	End Method

	Method Test_SchemaCreationUsesCallerTransaction() { test }
		Local orm:TOrm = TOrm.Create("DUCKDB")
		orm.RegisterType("TDuckDBOrmEntry").tableName = "duckdb_orm_entry"

		Using Local tx:TOrmTransaction = orm.StartTransaction(False)
		Do
			orm.CreateTable("TDuckDBOrmEntry")
			AssertTrue(orm.db.TableExists("duckdb_orm_entry"), "table exists after CreateTable")
			tx.Rollback()
		End Using

		AssertFalse(orm.db.TableExists("duckdb_orm_entry"), "rollback removes table")
		Local q:TDatabaseQuery = orm.db.ExecuteQuery("SELECT sequence_name FROM duckdb_sequences() WHERE sequence_name = '__orm_duckdb_orm_entry_id_seq'")
		AssertFalse(orm.db.HasError())
		AssertFalse(q.NextRow(), "rollback removes sequence")
		q.Free()

		orm.CreateTable("TDuckDBOrmEntry")
		AssertTrue(orm.db.TableExists("duckdb_orm_entry"), "table exists after CreateTable")
		orm.db.Close()
	End Method
End Type

Function ModelDao:TOrmDaoBase(orm:TOrm, typeName:String)
	Local dao:TOrmDaoBase = New TOrmDaoBase
	dao.orm = orm
	dao.model = orm.RegisterType(typeName)
	Return dao
End Function

Type TDuckDBOrmItem
	Field code:String { pk }
	Field quantity:Int { index }
End Type

Type TDuckDBOrmKeyOnly
	Field id:Long { pk auto }
End Type

Type TDuckDBOrmEntry
	Field id:Long { pk auto }
	Field enabled:Int { bool }
	Field byteValue:Byte
	Field shortValue:Short
	Field unsignedInt:UInt
	Field unsignedLong:ULong
	Field amount:TDecimal = Decimal("0")
	Field data:TDuckDBOrmData { json nullable }
End Type

Type TDuckDBOrmData
	Field label:String
End Type
