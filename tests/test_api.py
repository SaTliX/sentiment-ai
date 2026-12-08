import pytest
from fastapi.testclient import TestClient

from src.main import app
from src.model import SentimentModel

client = TestClient(app)
model = SentimentModel()


def test_health():
    r = client.get("/health")
    assert r.status_code == 200
    assert r.json() == {"status": "ok"}


@pytest.mark.parametrize("text, label", [
    ("Ce produit est excellent !", "POSITIVE"),
    ("Service horrible, le pire de tous", "NEGATIVE"),
    ("Livraison reçue mardi", "NEUTRAL"),
    ("Bon produit mais emballage mauvais", "NEUTRAL"),
    ("Je déteste attendre", "NEGATIVE"),
])
def test_predict_labels(text, label):
    r = client.post("/predict", json={"text": text})
    assert r.status_code == 200
    data = r.json()
    assert data["label"] == label
    assert data["text"] == text


@pytest.mark.parametrize("text", ["Bonjour, rien de normal ici", "Un nullement amalgame"])
def test_whole_words_only(text):
    # "bon" in "bonjour", "mal" in "normal", "nul" in "nullement" must not count.
    assert model.predict(text)["label"] == "NEUTRAL"


def test_score_is_capped_at_one():
    text = "super bon excellent parfait adore bien aime"
    data = client.post("/predict", json={"text": text}).json()
    assert data["label"] == "POSITIVE"
    assert data["score"] == 1.0


@pytest.mark.parametrize("payload", [{"text": ""}, {"text": "x" * 5001}, {}, {"text": 42}])
def test_invalid_input_is_rejected(payload):
    assert client.post("/predict", json=payload).status_code == 422


def test_metrics_count_predictions():
    client.post("/predict", json={"text": "super"})
    body = client.get("/metrics").text
    assert 'sentiment_predictions_total{label="POSITIVE",status="ok"}' in body
    assert "sentiment_prediction_duration_seconds_bucket" in body
    assert "http_requests_total" in body


def test_model_error_is_counted(monkeypatch):
    def boom(text):
        raise RuntimeError("model failure")

    monkeypatch.setattr("src.main.model.predict", boom)
    with pytest.raises(RuntimeError):
        client.post("/predict", json={"text": "super"})
    metric = 'sentiment_predictions_total{label="UNKNOWN",status="error"}'
    assert metric in client.get("/metrics").text
