execute_process(COMMAND gzip -9nc "${src}" OUTPUT_FILE "${dest}"
                COMMAND_ERROR_IS_FATAL ANY)
