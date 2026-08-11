package com.example.messaging;

import java.util.logging.Level;
import java.util.logging.Logger;

import jakarta.ejb.ActivationConfigProperty;
import jakarta.ejb.MessageDriven;
import jakarta.jms.JMSException;
import jakarta.jms.Message;
import jakarta.jms.MessageListener;
import jakarta.jms.TextMessage;

/**
 * Minimal MDB that consumes from the same queue and logs each message.
 *
 * It exists for two reasons:
 *  1. It exercises the <Container id="MOMMdbContainer" ctype="MESSAGE">
 *     definition from tomee.xml (the MDB container is bound to
 *     MOMResourceAdapter, exactly like the original configuration).
 *  2. It gives an easy way to verify end-to-end delivery: every message
 *     POSTed to /api/messages shows up in the TomEE log, having gone
 *     REST -> RA -> TLS -> broker -> TLS -> RA -> MDB.
 *
 * Delete this class if you want a publish-only sample (messages then stay
 * on the queue and can be browsed in the ActiveMQ web console instead).
 */
@MessageDriven(activationConfig = {
        @ActivationConfigProperty(propertyName = "destinationType", propertyValue = "jakarta.jms.Queue"),
        @ActivationConfigProperty(propertyName = "destination", propertyValue = "sample.messages")
})
public class IncomingMessageLogger implements MessageListener {

    private static final Logger LOG = Logger.getLogger(IncomingMessageLogger.class.getName());

    @Override
    public void onMessage(Message message) {
        try {
            if (message instanceof TextMessage text) {
                LOG.info("MDB received message from 'sample.messages': " + text.getText());
            } else {
                LOG.info("MDB received non-text message: " + message);
            }
        } catch (JMSException e) {
            LOG.log(Level.SEVERE, "Failed to read JMS message", e);
        }
    }
}
