import json, os, urllib.request
import boto3, jwt, pymysql
from botocore import UNSIGNED
from botocore.config import Config
from fastapi import Cookie, Depends, FastAPI, HTTPException, Response
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel

REGION = os.environ.get("AWS_REGION", "eu-central-1")
POOL_ID = os.environ["COGNITO_USER_POOL_ID"]
CLIENT_ID = os.environ["COGNITO_CLIENT_ID"]
API_URL = os.environ["LIFECYCLE_API_URL"].rstrip("/")
ISSUER = f"https://cognito-idp.{REGION}.amazonaws.com/{POOL_ID}"

cognito = boto3.client("cognito-idp", region_name=REGION, config=Config(signature_version=UNSIGNED))
jwks = jwt.PyJWKClient(f"{ISSUER}/.well-known/jwks.json")
app = FastAPI(title="Innovatech HR portal")


def db():
    return pymysql.connect(host=os.environ["DB_HOST"], user=os.environ.get("DB_USER", "admin"),
                           password=os.environ["DB_PASSWORD"], database=os.environ.get("DB_NAME", "appdb"),
                           cursorclass=pymysql.cursors.DictCursor)


def query(sql, args=()):
    conn = db()
    try:
        with conn.cursor() as cur:
            cur.execute(sql, args)
            return cur.fetchall()
    finally:
        conn.close()


def current_user(id_token: str = Cookie(None)):
    """Zero Trust: every request re-verifies the token (signature, issuer, audience, expiry)."""
    if not id_token:
        raise HTTPException(401, "Not signed in")
    try:
        key = jwks.get_signing_key_from_jwt(id_token).key
        claims = jwt.decode(id_token, key, algorithms=["RS256"], audience=CLIENT_ID, issuer=ISSUER)
    except Exception:
        raise HTTPException(401, "Session expired, sign in again")
    claims["groups"] = claims.get("cognito:groups", [])
    claims["token"] = id_token
    return claims


def hr_only(user=Depends(current_user)):
    if "HR_Admin" not in user["groups"]:
        raise HTTPException(403, "HR access only")
    return user


def call_lifecycle(path, payload, token):
    req = urllib.request.Request(f"{API_URL}{path}", data=json.dumps(payload).encode(), method="POST",
                                 headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            return json.loads(r.read())
    except urllib.error.HTTPError as e:
        raise HTTPException(e.code, f"Lifecycle API refused the request ({e.code})")


class Login(BaseModel):
    email: str
    password: str
    new_password: str | None = None
    session: str | None = None


class Onboard(BaseModel):
    name: str
    email: str
    department: str
    role: str


@app.get("/health")
def health():
    return {"ok": True}


@app.post("/api/login")
def login(body: Login, response: Response):
    try:
        if body.session:  # first login after onboarding: employee must choose their own password
            res = cognito.respond_to_auth_challenge(ClientId=CLIENT_ID, ChallengeName="NEW_PASSWORD_REQUIRED",
                Session=body.session, ChallengeResponses={"USERNAME": body.email, "NEW_PASSWORD": body.new_password})
        else:
            res = cognito.initiate_auth(ClientId=CLIENT_ID, AuthFlow="USER_PASSWORD_AUTH",
                AuthParameters={"USERNAME": body.email, "PASSWORD": body.password})
    except cognito.exceptions.NotAuthorizedException:
        raise HTTPException(401, "Wrong email or password, or the account is disabled")
    except cognito.exceptions.UserNotFoundException:
        raise HTTPException(401, "Wrong email or password, or the account is disabled")
    if res.get("ChallengeName") == "NEW_PASSWORD_REQUIRED":
        return {"challenge": "NEW_PASSWORD_REQUIRED", "session": res["Session"]}
    response.set_cookie("id_token", res["AuthenticationResult"]["IdToken"], httponly=True, samesite="strict", max_age=3600)
    return {"ok": True}


@app.post("/api/logout")
def logout(response: Response):
    response.delete_cookie("id_token")
    return {"ok": True}


@app.get("/api/me")
def me(user=Depends(current_user)):
    rows = query("SELECT name, email, department, role, status, created_at FROM employees WHERE email=%s", (user["email"],))
    return {"email": user["email"], "groups": user["groups"], "employee": rows[0] if rows else None}


@app.get("/api/employees")
def employees(user=Depends(hr_only)):
    return query("SELECT id, name, email, department, role, status, created_at FROM employees ORDER BY id DESC")


@app.get("/api/events")
def events(user=Depends(hr_only)):
    return query("SELECT e.id, e.event_type, e.actor, e.created_at, p.email FROM lifecycle_events e "
                 "JOIN employees p ON p.id = e.employee_id ORDER BY e.id DESC LIMIT 30")


@app.post("/api/employees/onboard")
def onboard(body: Onboard, user=Depends(hr_only)):
    return call_lifecycle("/onboard", {**body.model_dump(), "requested_by": user["email"]}, user["token"])


@app.post("/api/employees/{emp_id}/offboard")
def offboard(emp_id: int, user=Depends(hr_only)):
    return call_lifecycle("/offboard", {"employee_id": emp_id, "requested_by": user["email"]}, user["token"])


@app.get("/")
def index():
    return FileResponse("static/index.html")


app.mount("/static", StaticFiles(directory="static"), name="static")
