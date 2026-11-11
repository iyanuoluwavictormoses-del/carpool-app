from fastapi import FastAPI

app = FastAPI(title="Carpool API")

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

app.add_middleware(
       CORSMiddleware,
       allow_origins=["*"],
       allow_methods=["*"],
       allow_headers=["*"],
   )
from app.routes import zones

app.include_router(zones.router)


@app.get("/health")
def health():
    return {"status": "ok"}

from sqlalchemy import text
from app.database import engine


@app.get("/db-check")
def db_check():
    with engine.connect() as conn:
        conn.execute(text("SELECT 1"))
    return {"database": "connected"}
    
from app.routes import stops

app.include_router(stops.router)    

from app.routes import auth
app.include_router(auth.router)

from app.routes import listings
app.include_router(listings.router)

from app.routes import bookings
app.include_router(bookings.router)

from app.routes import payments
app.include_router(payments.router)