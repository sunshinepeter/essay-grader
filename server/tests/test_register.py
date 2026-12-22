def test_register_creates_teacher_account_and_logs_in(client):
    payload = {"name": "新老师", "login": "newteacher01", "password": "secret123", "school_name": "示例中学"}
    resp = client.post("/api/auth/register", json=payload)
    assert resp.status_code == 201, resp.text
    data = resp.json()
    assert data["token_type"] == "bearer"
    assert data["user"]["role"] == "teacher"
    assert data["user"]["name"] == "新老师"
    assert data["user"]["login"] == "newteacher01"

    headers = {"Authorization": "Bearer " + data["access_token"]}
    me = client.get("/api/auth/me", headers=headers)
    assert me.status_code == 200
    assert me.json()["login"] == "newteacher01"

    login = client.post("/api/auth/login", json={"login": "newteacher01", "password": "secret123"})
    assert login.status_code == 200
    assert login.json()["user"]["id"] == data["user"]["id"]


def test_register_rejects_duplicate_and_invalid_input(client):
    payload = {"name": "老师甲", "login": "dupuser01", "password": "secret123"}
    first = client.post("/api/auth/register", json=payload)
    assert first.status_code == 201
    dup = client.post("/api/auth/register", json=payload)
    assert dup.status_code == 409
    assert "已被注册" in dup.json()["detail"]

    short_pwd = client.post("/api/auth/register", json={"name": "老师乙", "login": "shortpwd01", "password": "123"})
    assert short_pwd.status_code == 400
    no_name = client.post("/api/auth/register", json={"name": "  ", "login": "noname01", "password": "secret123"})
    assert no_name.status_code == 400
    short_login = client.post("/api/auth/register", json={"name": "老师丙", "login": "a", "password": "secret123"})
    assert short_login.status_code == 400


def test_register_school_membership(client):
    a = client.post(
        "/api/auth/register",
        json={"name": "同校老师A", "login": "sameschoolA", "password": "secret123", "school_name": "注册测试中学"},
    )
    b = client.post(
        "/api/auth/register",
        json={"name": "同校老师B", "login": "sameschoolB", "password": "secret123", "school_name": "注册测试中学"},
    )
    solo = client.post(
        "/api/auth/register",
        json={"name": "独立老师", "login": "soloteacher01", "password": "secret123"},
    )
    assert a.status_code == 201 and b.status_code == 201 and solo.status_code == 201
    assert a.json()["user"]["school_id"] == b.json()["user"]["school_id"]
    assert solo.json()["user"]["school_id"] != a.json()["user"]["school_id"]
    solo_token = solo.json()["access_token"]
    solo_classes = client.get("/api/classes", headers={"Authorization": "Bearer " + solo_token})
    assert solo_classes.status_code == 200
    assert solo_classes.json() == []
