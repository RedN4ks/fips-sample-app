package com.example.messaging;

import jakarta.ws.rs.ApplicationPath;
import jakarta.ws.rs.core.Application;

/**
 * Activates JAX-RS under the /api prefix, so the endpoint becomes
 * POST /api/messages (the WAR is deployed as the ROOT context).
 */
@ApplicationPath("api")
public class MessagesApplication extends Application {
}
