/*
===============================================================================
Stored Procedure: Load Bronze Layer (Source -> Bronze)
===============================================================================
Script Purpose:
    Loads the 9 Olist CSV files into the 'bronze' schema.
    For each table it:
    - Truncates the table.
    - Loads the CSV file with BULK INSERT.
    - Prints the row count and load time.
    At the end it prints a summary table with all row counts and durations.

Parameters:
    None.

Usage Example:
    EXEC bronze.load_bronze;

Note:
    - Change @base_path to the folder that holds your CSV files.
    - FORMAT = 'CSV' and FIELDQUOTE handle quoted fields that contain commas or
      line breaks (review_comment_message). Requires SQL Server 2017 or later.
    - CODEPAGE = '65001' reads the files as UTF-8.
    - ROWTERMINATOR = '0x0a' handles LF line endings.
    - The load order does not matter, there are no foreign keys in bronze.
===============================================================================
*/

CREATE OR ALTER PROCEDURE bronze.load_bronze AS
BEGIN
    SET NOCOUNT ON;

    ------------------------------------------------------------------
    -- Settings
    ------------------------------------------------------------------
    DECLARE @base_path NVARCHAR(500) = N'D:\Hashir\olist-ecommerce-data-warehouse\datasets\';
    DECLARE @line_eq   NVARCHAR(70)  = REPLICATE(N'=', 70);
    DECLARE @line_dash NVARCHAR(70)  = REPLICATE(N'-', 70);

    -- One row per table: load order, target table, source file
    DECLARE @files TABLE (
        step        INT           NOT NULL PRIMARY KEY,
        table_name  NVARCHAR(128) NOT NULL,
        file_name   NVARCHAR(200) NOT NULL,
        row_count   INT           NULL,
        duration_ms INT           NULL
    );

    INSERT INTO @files (step, table_name, file_name) VALUES
        (1, N'customers',                         N'olist_customers_dataset.csv'),
        (2, N'geolocation',                       N'olist_geolocation_dataset.csv'),
        (3, N'order_items',                       N'olist_order_items_dataset.csv'),
        (4, N'order_payments',                    N'olist_order_payments_dataset.csv'),
        (5, N'order_reviews',                     N'olist_order_reviews_dataset.csv'),
        (6, N'orders',                            N'olist_orders_dataset.csv'),
        (7, N'products',                          N'olist_products_dataset.csv'),
        (8, N'sellers',                           N'olist_sellers_dataset.csv'),
        (9, N'product_category_name_translation', N'product_category_name_translation.csv');

    ------------------------------------------------------------------
    -- Working variables
    ------------------------------------------------------------------
    DECLARE @total       INT = (SELECT COUNT(*) FROM @files);
    DECLARE @step        INT = 1;
    DECLARE @table       NVARCHAR(128);
    DECLARE @file        NVARCHAR(200);
    DECLARE @sql         NVARCHAR(MAX);
    DECLARE @rows        INT;
    DECLARE @ms          INT;
    DECLARE @t0          DATETIME2;
    DECLARE @batch_start DATETIME2 = SYSDATETIME();
    DECLARE @total_rows  BIGINT;
    DECLARE @total_ms    INT;

    BEGIN TRY
        PRINT @line_eq;
        PRINT N'  BRONZE LAYER LOAD';
        PRINT N'  Started : ' + CONVERT(NVARCHAR(19), @batch_start, 120);
        PRINT N'  Tables  : ' + CAST(@total AS NVARCHAR(10));
        PRINT @line_eq;

        ------------------------------------------------------------------
        -- Load each table
        ------------------------------------------------------------------
        WHILE @step <= @total
        BEGIN
            SELECT @table = table_name, @file = file_name
            FROM @files
            WHERE step = @step;

            PRINT N'';
            PRINT N'[' + CAST(@step AS NVARCHAR(10)) + N'/' + CAST(@total AS NVARCHAR(10)) + N'] bronze.' + @table;
            PRINT N'     File     : ' + @file;

            SET @t0 = SYSDATETIME();

            -- Truncate
            SET @sql = N'TRUNCATE TABLE bronze.' + QUOTENAME(@table) + N';';
            EXEC sys.sp_executesql @sql;

            -- Load CSV using BULK INSERT
            SET @sql = N'BULK INSERT bronze.' + QUOTENAME(@table)
                     + N' FROM ''' + REPLACE(@base_path + @file, N'''', N'''''') + N''''
                     + N' WITH (FORMAT = ''CSV'', FIELDQUOTE = ''"'', FIRSTROW = 2,'
                     + N' FIELDTERMINATOR = '','', ROWTERMINATOR = ''0x0a'','
                     + N' CODEPAGE = ''65001'', TABLOCK);';

            EXEC sys.sp_executesql @sql;

            SET @ms = DATEDIFF(MILLISECOND, @t0, SYSDATETIME());

            -- Count rows after the timer stops
            SET @sql = N'SELECT @r = COUNT(*) FROM bronze.' + QUOTENAME(@table) + N';';
            EXEC sys.sp_executesql
                @sql,
                N'@r INT OUTPUT',
                @r = @rows OUTPUT;

            UPDATE @files
            SET row_count = @rows,
                duration_ms = @ms
            WHERE step = @step;

            PRINT N'     Rows     : ' + FORMAT(@rows, N'N0', N'en-US');
            PRINT N'     Duration : ' + FORMAT(@ms / 1000.0, N'N2', N'en-US') + N' sec';
            PRINT @line_dash;

            SET @step += 1;
        END;

        ------------------------------------------------------------------
        -- Summary
        ------------------------------------------------------------------
        SELECT
            @total_rows = SUM(CAST(row_count AS BIGINT)),
            @total_ms = SUM(duration_ms)
        FROM @files;

        PRINT N'';
        PRINT @line_eq;
        PRINT N'  SUMMARY';
        PRINT @line_eq;
        PRINT N'  ' + LEFT(N'Table' + REPLICATE(N' ', 42), 42)
                     + RIGHT(REPLICATE(N' ', 12) + N'Rows', 12)
                     + RIGHT(REPLICATE(N' ', 14) + N'Duration', 14);
        PRINT N'  ' + REPLICATE(N'-', 42)
                     + REPLICATE(N'-', 12)
                     + REPLICATE(N'-', 14);

        SET @step = 1;

        WHILE @step <= @total
        BEGIN
            SELECT
                @table = table_name,
                @rows = row_count,
                @ms = duration_ms
            FROM @files
            WHERE step = @step;

            PRINT N'  ' + LEFT(N'bronze.' + @table + REPLICATE(N' ', 42), 42)
                         + RIGHT(REPLICATE(N' ', 12) + FORMAT(@rows, N'N0', N'en-US'), 12)
                         + RIGHT(REPLICATE(N' ', 14) + FORMAT(@ms / 1000.0, N'N2', N'en-US') + N' sec', 14);

            SET @step += 1;
        END;

        PRINT N'  ' + REPLICATE(N'-', 42)
                     + REPLICATE(N'-', 12)
                     + REPLICATE(N'-', 14);

        PRINT N'  ' + LEFT(N'Total' + REPLICATE(N' ', 42), 42)
                     + RIGHT(REPLICATE(N' ', 12) + FORMAT(@total_rows, N'N0', N'en-US'), 12)
                     + RIGHT(REPLICATE(N' ', 14)
                             + FORMAT(DATEDIFF(MILLISECOND, @batch_start, SYSDATETIME()) / 1000.0, N'N2', N'en-US')
                             + N' sec', 14);

        PRINT @line_eq;
        PRINT N'  Bronze layer load completed successfully';
        PRINT @line_eq;
    END TRY

    BEGIN CATCH
        PRINT N'';
        PRINT @line_eq;
        PRINT N'  BRONZE LAYER LOAD FAILED';
        PRINT @line_eq;
        PRINT N'  Step    : ' + CAST(@step AS NVARCHAR(10)) + N'/' + CAST(@total AS NVARCHAR(10))
                              + N' (bronze.' + ISNULL(@table, N'n/a') + N')';
        PRINT N'  Message : ' + ERROR_MESSAGE();
        PRINT N'  Number  : ' + CAST(ERROR_NUMBER() AS NVARCHAR(10));
        PRINT N'  State   : ' + CAST(ERROR_STATE() AS NVARCHAR(10));
        PRINT N'  Tables before step ' + CAST(@step AS NVARCHAR(10)) + N' were loaded. This table and the rest were not.';
        PRINT @line_eq;

        THROW;
    END CATCH
END;
GO

-- Execute Bronze layer load
-- EXEC bronze.load_bronze;
