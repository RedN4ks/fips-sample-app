package com.example.messaging;

/**
 * JSON request body of POST /api/messages, e.g. {"message": "Hello World"}.
 * Deserialized by JSON-B (Apache Johnzon, shipped with TomEE).
 */
public class MessagePayload {

    private String message;

    public String getMessage() {
        return message;
    }

    public void setMessage(String message) {
        this.message = message;
    }
}
