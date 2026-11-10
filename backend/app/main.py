from fastapi import FastAPI

app = FastAPI(title="Carpool API")


@app.get("/health")
def health():
    return {"status": "ok"}