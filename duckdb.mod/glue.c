#include <brl.mod/blitz.mod/blitz.h>
#include "duckdb/duckdb.h"

#include <stdlib.h>

duckdb_result *bmx_duckdb_create_result(void) {
	return calloc(1, sizeof(duckdb_result));
}

void bmx_duckdb_destroy_result(duckdb_result *result) {
	duckdb_destroy_result(result);
	free(result);
}

duckdb_data_chunk bmx_duckdb_fetch_chunk(duckdb_result *result) {
	return duckdb_fetch_chunk(*result);
}

int bmx_duckdb_has_rows(duckdb_result *result) {
	return duckdb_result_return_type(*result) == DUCKDB_RESULT_TYPE_QUERY_RESULT;
}

duckdb_state bmx_duckdb_bind_text(duckdb_prepared_statement statement, idx_t index, BBString *value) {
	size_t length;
	unsigned char *text = bbStringToUTF8StringLen(value, &length);
	duckdb_state state = duckdb_bind_varchar_length(statement, index, (const char *)text, length);
	bbMemFree(text);
	return state;
}

int bmx_duckdb_is_null(duckdb_vector vector, idx_t row) {
	uint64_t *validity = duckdb_vector_get_validity(vector);
	return validity && !duckdb_validity_row_is_valid(validity, row);
}

int bmx_duckdb_read_int(const void *data, idx_t row, duckdb_type type) {
	switch (type) {
		case DUCKDB_TYPE_BOOLEAN: return ((const bool *)data)[row];
		case DUCKDB_TYPE_TINYINT: return ((const int8_t *)data)[row];
		case DUCKDB_TYPE_SMALLINT: return ((const int16_t *)data)[row];
		case DUCKDB_TYPE_UTINYINT: return ((const uint8_t *)data)[row];
		case DUCKDB_TYPE_USMALLINT: return ((const uint16_t *)data)[row];
		default: return ((const int32_t *)data)[row];
	}
}

const char *bmx_duckdb_read_bytes(duckdb_string_t *data, idx_t row, uint32_t *length) {
	*length = duckdb_string_t_length(data[row]);
	return duckdb_string_t_data(&data[row]);
}

void bmx_duckdb_decimal_details(duckdb_result *result, idx_t column, int *width, int *scale, int *storage) {
	duckdb_logical_type type = duckdb_column_logical_type(result, column);
	*width = duckdb_decimal_width(type);
	*scale = duckdb_decimal_scale(type);
	*storage = duckdb_decimal_internal_type(type);
	duckdb_destroy_logical_type(&type);
}

char *bmx_duckdb_read_text(const void *data, idx_t row, duckdb_type type, int width, int scale, int storage) {
	duckdb_value value;
	switch (type) {
		case DUCKDB_TYPE_DATE:
			value = duckdb_create_date(((const duckdb_date *)data)[row]);
			break;
		case DUCKDB_TYPE_TIME:
			value = duckdb_create_time(((const duckdb_time *)data)[row]);
			break;
		case DUCKDB_TYPE_TIMESTAMP:
			value = duckdb_create_timestamp(((const duckdb_timestamp *)data)[row]);
			break;
		case DUCKDB_TYPE_TIMESTAMP_S:
			value = duckdb_create_timestamp_s(((const duckdb_timestamp_s *)data)[row]);
			break;
		case DUCKDB_TYPE_TIMESTAMP_MS:
			value = duckdb_create_timestamp_ms(((const duckdb_timestamp_ms *)data)[row]);
			break;
		case DUCKDB_TYPE_TIMESTAMP_NS:
			value = duckdb_create_timestamp_ns(((const duckdb_timestamp_ns *)data)[row]);
			break;
		case DUCKDB_TYPE_TIMESTAMP_TZ:
			value = duckdb_create_timestamp_tz(((const duckdb_timestamp *)data)[row]);
			break;
		case DUCKDB_TYPE_HUGEINT:
			value = duckdb_create_hugeint(((const duckdb_hugeint *)data)[row]);
			break;
		case DUCKDB_TYPE_UHUGEINT:
			value = duckdb_create_uhugeint(((const duckdb_uhugeint *)data)[row]);
			break;
		case DUCKDB_TYPE_DECIMAL: {
			duckdb_decimal decimal = {0};
			decimal.width = width;
			decimal.scale = scale;
			if (storage == DUCKDB_TYPE_HUGEINT) {
				decimal.value = ((const duckdb_hugeint *)data)[row];
			} else {
				int64_t number;
				switch (storage) {
					case DUCKDB_TYPE_SMALLINT: number = ((const int16_t *)data)[row]; break;
					case DUCKDB_TYPE_INTEGER: number = ((const int32_t *)data)[row]; break;
					default: number = ((const int64_t *)data)[row]; break;
				}
				decimal.value.lower = (uint64_t)number;
				decimal.value.upper = number < 0 ? -1 : 0;
			}
			value = duckdb_create_decimal(decimal);
			break;
		}
		default:
			return NULL;
	}
	char *text = duckdb_get_varchar(value);
	duckdb_destroy_value(&value);
	return text;
}
