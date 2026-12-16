import { z } from "zod";

// 1. Input contract (only rawText comes from the HTTP request)
export const ParseResumeInputSchema = z.object({
  rawText: z
    .string()
    .trim()
    .min(50, "Resume text is too short")
    .max(50000, "Resume text exceeds limit"),
});

// 2. Standalone building blocks
const ExperienceItemSchema = z.object({
  role: z.string(),
  company: z.string(),
  startDate: z.string().nullable(),
  endDate: z.string().nullable(),
  bullets: z.array(z.string()),
  evidenceQuote: z.string(),
});

const ProjectItemSchema = z.object({
  name: z.string(),
  techStack: z.array(z.string()),
  description: z.string(),
  evidenceQuote: z.string(),
});

const SkillItemSchema = z.object({
  name: z.string(),
  category: z.enum(["language", "framework", "database", "tool", "other"]),
  evidenceQuote: z.string(),
});

// 3. Output contract (validates Gemini's JSON response)
export const ParsedResumeSchema = z.object({
  basics: z.object({
    fullName: z.string().nullable(),
    email: z.string().nullable(),
    phone: z.string().nullable(),
    location: z.string().nullable(),
    summary: z.string().nullable(),
  }),
  skills: z.array(SkillItemSchema),
  experiences: z.array(ExperienceItemSchema),
  projects: z.array(ProjectItemSchema),
  education: z.array(
    z.object({
      institution: z.string(),
      degree: z.string(),
      year: z.string().nullable(),
    })
  ),
});