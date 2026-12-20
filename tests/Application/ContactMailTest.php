<?php

namespace App\Tests\Application;

use Symfony\Bundle\FrameworkBundle\Test\WebTestCase;

class ContactMailTest extends WebTestCase
{
    public function testContactEmailsUseAuthenticatedSenderAndReplyToVisitor(): void
    {
        $client = static::createClient();
        $crawler = $client->request('GET', '/en/contact-me');

        $form = $crawler->selectButton('Send')->form([
            'message_form[name]' => 'Portfolio Visitor',
            'message_form[email]' => 'visitor@example.com',
            'message_form[subject]' => 'A valid test subject',
            'message_form[content]' => 'This is a valid test message with enough characters.',
        ]);
        $client->submit($form);

        $this->assertResponseRedirects('/en/contact-me');
        self::assertQueuedEmailCount(3);

        $emails = self::getMailerMessages();
        foreach ($emails as $email) {
            self::assertEmailAddressContains($email, 'From', 'noreply@yannlo.com');
            self::assertEmailAddressNotContains($email, 'From', 'visitor@example.com');
        }

        self::assertEmailAddressContains($emails[0], 'To', 'contact@yannlo.com');
        self::assertEmailAddressContains($emails[0], 'Reply-To', 'visitor@example.com');
        self::assertEmailAddressContains($emails[1], 'To', 'visitor@example.com');
        self::assertEmailAddressContains($emails[2], 'To', 'yannlo.795@gmail.com');
    }
}
