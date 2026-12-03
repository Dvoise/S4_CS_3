"""Employee lifecycle Lambdas: onboard, workspace, offboard (Step Functions tasks) and api (HR-only entry point)."""
import json, os, re
import boto3

cognito = boto3.client("cognito-idp")
sfn = boto3.client("stepfunctions")
POOL = os.environ.get("COGNITO_USER_POOL_ID")
# Cognito group -> Ansible device_role (ansible/vars/apps.yml) and the apps that role gets
ROLES = {"Role1_Developer": "it", "Role2_Finance": "finance", "HR_Admin": "hr"}
APPS = {"hr": ["gnumeric"], "it": ["ncdu", "tree"], "finance": ["bc"]}


def db():
    import pymysql
    return pymysql.connect(host=os.environ["DB_HOST"], user=os.environ["DB_USER"], password=os.environ["DB_PASSWORD"],
                           database=os.environ["DB_NAME"], connect_timeout=5, cursorclass=pymysql.cursors.DictCursor)


def log(cur, emp_id, event, actor, detail=None):
    cur.execute("INSERT INTO lifecycle_events (employee_id, event_type, detail, actor) VALUES (%s,%s,%s,%s)",
                (emp_id, event, json.dumps(detail or {}), actor))


def attr(attrs, name):
    return next((a["Value"] for a in attrs if a["Name"] == name), None)


def onboard_handler(event, context):
    name, email, dept, role = (event[k] for k in ("name", "email", "department", "role"))
    actor = event.get("requested_by", "stepfunctions")
    if role not in ROLES:
        raise ValueError(f"Invalid role: {role}")
    args = dict(UserPoolId=POOL, Username=email, UserAttributes=[
        {"Name": "email", "Value": email}, {"Name": "email_verified", "Value": "true"}, {"Name": "name", "Value": name},
        {"Name": "custom:department", "Value": dept}, {"Name": "custom:role", "Value": role}])
    temp = os.environ.get("DEMO_TEMP_PASSWORD")
    if temp:  # demo mode: no email, the HR person hands over this temporary password
        args.update(TemporaryPassword=temp, MessageAction="SUPPRESS")
    else:
        args["DesiredDeliveryMediums"] = ["EMAIL"]
    try:
        sub = attr(cognito.admin_create_user(**args)["User"]["Attributes"], "sub")
    except cognito.exceptions.UsernameExistsException:  # a Step Functions retry must not fail
        sub = attr(cognito.admin_get_user(UserPoolId=POOL, Username=email)["UserAttributes"], "sub")
    cognito.admin_add_user_to_group(UserPoolId=POOL, Username=email, GroupName=role)

    conn = db()
    try:
        with conn.cursor() as cur:
            cur.execute("INSERT INTO employees (name, email, department, status, role, cognito_sub) "
                        "VALUES (%s,%s,%s,'PENDING',%s,%s) ON DUPLICATE KEY UPDATE id=LAST_INSERT_ID(id)",
                        (name, email, dept, role, sub))
            emp_id = cur.lastrowid
            log(cur, emp_id, "IDENTITY_CREATED", actor, {"role": role})
        conn.commit()
    finally:
        conn.close()
    return {"employee_id": emp_id, "email": email, "role": role, "requested_by": actor}


def workspace_handler(event, context):
    device_role = ROLES[event["role"]]
    cmd = f"cd ansible && ansible-playbook site.yml -e device_role={device_role}"
    conn = db()
    try:
        with conn.cursor() as cur:
            cur.execute("UPDATE employees SET status='ACTIVE' WHERE id=%s AND status='PENDING'", (event["employee_id"],))
            log(cur, event["employee_id"], "WORKSPACE_PROVISIONED", event.get("requested_by"),
                {"device_role": device_role, "apps": APPS[device_role], "ansible": cmd})
        conn.commit()
    finally:
        conn.close()
    return {**event, "device_role": device_role, "apps": APPS[device_role], "ansible_command": cmd}


def offboard_handler(event, context):
    emp_id, actor = int(event["employee_id"]), event.get("requested_by", "stepfunctions")
    conn = db()
    try:
        with conn.cursor() as cur:
            cur.execute("SELECT email, status FROM employees WHERE id=%s", (emp_id,))
            emp = cur.fetchone()
            if not emp:
                raise ValueError(f"Unknown employee {emp_id}")
            if emp["status"] == "OFFBOARDED":
                return {"employee_id": emp_id, "status": "OFFBOARDED"}
            try:  # revoke access first, then remove the personal data
                cognito.admin_disable_user(UserPoolId=POOL, Username=emp["email"])
                cognito.admin_user_global_sign_out(UserPoolId=POOL, Username=emp["email"])
                cognito.admin_delete_user(UserPoolId=POOL, Username=emp["email"])
            except cognito.exceptions.UserNotFoundException:
                pass
            cur.execute("UPDATE employees SET name='Former employee', email=CONCAT('offboarded-', id, '@redacted.invalid'), "
                        "department='REDACTED', cognito_sub=NULL, status='OFFBOARDED' WHERE id=%s", (emp_id,))
            log(cur, emp_id, "OFFBOARDED_ANONYMIZED", actor, {"access_revoked": True, "personal_data_removed": True})
        conn.commit()
    finally:
        conn.close()
    return {"employee_id": emp_id, "status": "OFFBOARDED"}


def reply(code, body):
    return {"statusCode": code, "headers": {"Content-Type": "application/json"}, "body": json.dumps(body)}


def api_handler(event, context):
    claims = event["requestContext"]["authorizer"]["jwt"]["claims"]  # already verified by API Gateway
    if "HR_Admin" not in re.findall(r"[\w-]+", str(claims.get("cognito:groups", ""))):
        return reply(403, {"error": "HR access only"})
    try:
        body = json.loads(event.get("body") or "{}")
        actor = claims.get("email", "unknown")
        if event["rawPath"].endswith("/onboard"):
            payload = {k: str(body[k]).strip() for k in ("name", "email", "department", "role")}
            if payload["role"] not in ROLES or "@" not in payload["email"]:
                return reply(400, {"error": "Invalid role or email"})
            arn = os.environ["ONBOARD_ARN"]
        elif event["rawPath"].endswith("/offboard"):
            payload, arn = {"employee_id": int(body["employee_id"])}, os.environ["OFFBOARD_ARN"]
        else:
            return reply(404, {"error": "Not found"})
    except (KeyError, ValueError):
        return reply(400, {"error": "Missing or invalid fields"})
    payload["requested_by"] = actor
    ex = sfn.start_execution(stateMachineArn=arn, input=json.dumps(payload))
    return reply(200, {"executionArn": ex["executionArn"]})
