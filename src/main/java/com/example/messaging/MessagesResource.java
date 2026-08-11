package com.example.messaging;

import java.util.Map;
import java.util.logging.Logger;

import jakarta.annotation.Resource;
import jakarta.enterprise.context.RequestScoped;
import jakarta.jms.ConnectionFactory;
import jakarta.jms.JMSContext;
import jakarta.jms.Queue;
import jakarta.ws.rs.Consumes;
import jakarta.ws.rs.POST;
import jakarta.ws.rs.Path;
import jakarta.ws.rs.Produces;
import jakarta.ws.rs.core.MediaType;
import jakarta.ws.rs.core.Response;

/**
 * POST /api/messages
 * {"message": "Hello World"}
 *
 * Publishes the given text to the "sample.messages" queue on the ActiveMQ
 * broker.
 *
 * The important part: this class never touches an ActiveMQ class or URL. The
 * ConnectionFactory and Queue are injected from JNDI (java:comp/env/...) and
 * are backed by the "MOMConnectionFactory" / "MessagesQueue" resources
 * declared in conf/tomee.xml, which in turn ride on the
 * "MOMResourceAdapter" (ActiveMQResourceAdapter) — the same
 * ResourceAdapter -> ConnectionFactory model as the original application.
 */
@Path("messages")
@RequestScoped
public class MessagesResource {

    private static final Logger LOG = Logger.getLogger(MessagesResource.class.getName());

    /**
     * Matches <Resource id="MOMConnectionFactory" type="jakarta.jms.ConnectionFactory">
     * in tomee.xml. TomEE links java:comp/env/MOMConnectionFactory to that resource.
     */
    @Resource(name = "MOMConnectionFactory")
    private ConnectionFactory connectionFactory;

    /**
     * Matches <Resource id="MessagesQueue" type="jakarta.jms.Queue"> in tomee.xml.
     */
    @Resource(name = "MessagesQueue")
    private Queue messagesQueue;

    @POST
    @Consumes(MediaType.APPLICATION_JSON)
    @Produces(MediaType.APPLICATION_JSON)
    public Response publish(MessagePayload payload) {
        if (payload == null || payload.getMessage() == null || payload.getMessage().isBlank()) {
            return Response.status(Response.Status.BAD_REQUEST)
                    .entity(Map.of("error", "Request body must be {\"message\": \"...\"}"))
                    .build();
        }

        // JMS 3.x simplified API. The context is created from the RA-managed
        // connection factory; the broker URL, credentials and TLS settings all
        // come from tomee.xml / the container, not from this code.
        try (JMSContext context = connectionFactory.createContext()) {
            context.createProducer().send(messagesQueue, payload.getMessage());
        }

        LOG.info(() -> "Published message to queue 'sample.messages': " + payload.getMessage());

        return Response.status(Response.Status.CREATED)
                .entity(Map.of(
                        "status", "published",
                        "destination", "sample.messages",
                        "message", payload.getMessage()))
                .build();
    }
}
