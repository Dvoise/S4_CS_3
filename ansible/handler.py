import os
import boto3
import pymysql
from datetime import datetime

cognito = boto3.client("cognito-idp")
USER_POOL_ID = os.environ["COGNITO_USER_POOL_ID"]

ROLE_GROUP_MAP = {
    "Role1_Developer": "Role1_Developer",
    "Role2_Finance": "Role2_Finance",
    "HR_Admin": "HR_Admin",
}

def get_db_connection():
    return pymysql.connect(
        host=os.environ["DB_HOST"],
        user=os.environ["DB_USER"],
        password=os.environ["DB_PASSWORD"],
        database=os.environ["DB_NAME"],
        cursorclass=pymysql.cursors.DictCursor,
    )

def lambda_handler(event, context):
    email = event["email"]
    name = event["name"]
    department = event["department"]
    role = event["role"]

    if role not in ROLE_GROUP_MAP:
        raise ValueError(f"Invalid role specified: {role}")

    resp = cognito.admin_create_user(
        UserPoolId=USER_POOL_ID,
        Username=email,
        UserAttributes=[
            {"Name": "email", "Value": email},
            {"Name": "email_verified", "Value": "true"},
            {"Name": "name", "Value": name},
            {"Name": "custom:department", "Value": department},
            {"Name": "custom:role", "Value": role},
        ],
        DesiredDeliveryMediums=["EMAIL"],
    )
    cognito_sub = resp["User"]["Username"]

    cognito.admin_add_user_to_group(
        UserPoolId=USER_POOL_ID,
        Username=email,
        GroupName=ROLE_GROUP_MAP[role],
    )

    conn = get_db_connection()
    try:
        with conn.cursor() as cursor:
            sql = """
                INSERT INTO employees (name, email, department, status, role, cognito_sub)
                VALUES (%s, %s, %s, 'ACTIVE', %s, %s)
            """
            cursor.execute(sql, (name, email, department, role, cognito_sub))
            emp_id = cursor.lastrowid

            cursor.execute(
                "INSERT INTO audit_logs (employee_id, action, performed_by, details) VALUES (%s, %s, %s, %s)",
                (emp_id, "ONBOARD", "StepFunctions-Automation", f"Provisioned Cognito user & assigned {role}"),
            )
        conn.commit()
    finally:
        conn.close()

    return {
        "status": "USER_PROVISIONED",
        "employee_id": emp_id,
        "email": email,
        "role": role,
        "timestamp": datetime.utcnow().isoformat(),
    }
