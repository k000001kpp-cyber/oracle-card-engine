CREATE OR REPLACE PACKAGE pkg_rca_logger AS
    PROCEDURE sp_log_error(
        p_source_unit IN VARCHAR2,
        p_error_code  IN VARCHAR2,
        p_ref_key     IN VARCHAR2,
        p_detail_msg  IN VARCHAR2
    );
END pkg_rca_logger;
/

CREATE OR REPLACE PACKAGE BODY pkg_rca_logger AS
    PROCEDURE sp_log_error(
        p_source_unit IN VARCHAR2,
        p_error_code  IN VARCHAR2,
        p_ref_key     IN VARCHAR2,
        p_detail_msg  IN VARCHAR2
    ) IS
        PRAGMA AUTONOMOUS_TRANSACTION;
    BEGIN
        INSERT INTO rca_exception_log (source_unit, error_code, ref_key, detail_msg)
        VALUES (p_source_unit, p_error_code, p_ref_key, SUBSTR(p_detail_msg, 1, 400));
        COMMIT;
    END sp_log_error;
END pkg_rca_logger;
/
