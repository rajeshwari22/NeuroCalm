package com.neurocalm.dto;

/** Optional details supplied when a session ends. */
public record SessionEndDTO(Long durationSeconds, String note) {
    public SessionEndDTO(String note) {
        this(null, note);
    }
}
