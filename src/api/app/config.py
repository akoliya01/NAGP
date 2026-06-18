import os


class Settings:
    app_name: str = os.getenv("APP_NAME", "nagp-api")
    app_env: str = os.getenv("APP_ENV", "dev")
    app_version: str = os.getenv("APP_VERSION", "v1")

    db_host: str = os.getenv("DB_HOST", "postgres")
    db_port: int = int(os.getenv("DB_PORT", "5432"))
    db_name: str = os.getenv("DB_NAME", "appdb")
    db_user: str = os.getenv("DB_USER", "appuser")
    db_password: str = os.getenv("DB_PASSWORD", "")

    pool_min_size: int = int(os.getenv("DB_POOL_MIN_SIZE", "2"))
    pool_max_size: int = int(os.getenv("DB_POOL_MAX_SIZE", "20"))

    @property
    def db_conninfo(self) -> str:
        return (
            f"host={self.db_host} "
            f"port={self.db_port} "
            f"dbname={self.db_name} "
            f"user={self.db_user} "
            f"password={self.db_password} "
            "sslmode=disable"
        )


settings = Settings()
