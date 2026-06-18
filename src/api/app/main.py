from html import escape

from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import HTMLResponse

from app.config import settings
from app.db import check_connection, close_pool, fetch_records, open_pool

app = FastAPI(title=settings.app_name)


def _render_records_table(records: list[dict[str, object]]) -> str:
        rows_html = "\n".join(
                (
                        "<tr>"
                        f"<td>{escape(str(row.get('id', '')))}</td>"
                        f"<td>{escape(str(row.get('name', '')))}</td>"
                        f"<td>{escape(str(row.get('category', '')))}</td>"
                        f"<td>{escape(str(row.get('price', '')))}</td>"
                        "</tr>"
                )
                for row in records
        )
        return f"""
<!doctype html>
<html lang=\"en\">
<head>
    <meta charset=\"utf-8\" />
    <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\" />
    <title>NAGP Records</title>
    <style>
        body {{ font-family: Arial, sans-serif; margin: 24px; color: #1f2937; }}
        h1 {{ margin: 0 0 8px; }}
        p {{ margin: 0 0 16px; color: #4b5563; }}
        table {{ border-collapse: collapse; width: 100%; max-width: 900px; }}
        th, td {{ border: 1px solid #d1d5db; padding: 10px; text-align: left; }}
        th {{ background: #f3f4f6; }}
        tr:nth-child(even) {{ background: #f9fafb; }}
        .hint {{ margin-top: 14px; font-size: 14px; }}
    </style>
</head>
<body>
    <h1>Product Records</h1>
    <p>Total records: {len(records)}</p>
    <p><strong>Environment:</strong> {escape(settings.app_env)} | <strong>Version:</strong> {escape(settings.app_version)}</p>
    <table>
        <thead>
            <tr>
                <th>ID</th>
                <th>Name</th>
                <th>Category</th>
                <th>Price</th>
            </tr>
        </thead>
        <tbody>
            {rows_html}
        </tbody>
    </table>
    <p class=\"hint\">Need JSON? Use <code>/api/records?format=json</code></p>
</body>
</html>
"""


@app.on_event("startup")
def startup() -> None:
    # Keep startup lightweight so the container can become live even if
    # PostgreSQL is temporarily unavailable. Readiness still checks DB health.
    return None


@app.on_event("shutdown")
def shutdown() -> None:
    close_pool()


@app.api_route("/", methods=["GET", "HEAD"])
def root() -> dict[str, str]:
    return {"status": "healthy"}


@app.api_route("/health/live", methods=["GET", "HEAD"])
def liveness() -> dict[str, str]:
    return {"status": "alive"}


@app.api_route("/health/ready", methods=["GET", "HEAD"])
def readiness() -> dict[str, str]:
    try:
        check_connection()
    except Exception as exc:
        raise HTTPException(status_code=503, detail=f"database unavailable: {exc}") from exc
    return {"status": "ready"}


@app.get("/api/records", response_model=None)
def get_records(request: Request, format: str | None = None):
    try:
        records = fetch_records()
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"failed to fetch records: {exc}") from exc

    accept_header = request.headers.get("accept", "")
    wants_html = format == "html" or (format is None and "text/html" in accept_header)
    if wants_html:
        return HTMLResponse(content=_render_records_table(records))

    return {
        "count": len(records),
        "app": {
            "name": settings.app_name,
            "environment": settings.app_env,
            "version": settings.app_version,
        },
        "data": records,
    }


